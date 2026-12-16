package com.logseq.logseq

import java.io.File
import java.nio.file.Files
import org.eclipse.jgit.api.Git
import org.eclipse.jgit.revwalk.RevWalk
import org.eclipse.jgit.treewalk.TreeWalk
import org.junit.Assert.*
import org.junit.Test

class LocalGraphHistoryTest {
    private fun fixture(action: (File) -> Unit) {
        val root = Files.createTempDirectory("deltos-history-").toFile()
        try { File(root, "pages").mkdirs(); action(root) } finally { root.deleteRecursively() }
    }

    @Test fun recordsEditsRenamesAndDeletesWithReadableBlobs() = fixture { root ->
        val history = LocalGraphHistory(root)
        File(root, "pages/Äpfel.md").writeText("- Grüße 👋")
        history.changed(listOf("pages/Äpfel.md"))
        assertNotNull(history.commit())
        assertNull(history.commit())
        File(root, "pages/Äpfel.md").renameTo(File(root, "pages/Birnen.md"))
        history.changed(listOf("pages/Äpfel.md", "pages/Birnen.md"), listOf("pages/Birnen.md"))
        assertNotNull(history.commit())
        Git.open(root).use { git ->
            assertEquals(2, git.log().call().count())
            RevWalk(git.repository).use { walk ->
                val head = walk.parseCommit(git.repository.resolve("HEAD"))
                TreeWalk.forPath(git.repository, "pages/Birnen.md", head.tree).use { tree ->
                    assertEquals("- Grüße 👋", git.repository.open(tree.getObjectId(0)).bytes.toString(Charsets.UTF_8))
                }
                assertNull(TreeWalk.forPath(git.repository, "pages/Äpfel.md", head.tree))
            }
            assertTrue(git.repository.config.getSubsections("remote").isEmpty())
        }
    }

    @Test fun repairsPublicationAndDeletionAfterRestart() = fixture { root ->
        File(root, "pages/Old.md").writeText("old")
        LocalGraphHistory(root).apply { changed(listOf("pages/Old.md")) }.commit()
        File(root, "pages/Old.md").delete()
        File(root, "pages/New.md").writeText("new")
        assertNotNull(LocalGraphHistory(root).apply { changed(listOf("pages/Old.md", "pages/New.md"), listOf("pages/New.md")) }.commit())
        Git.open(root).use { git ->
            assertFalse(git.repository.readDirCache().findEntry("pages/New.md") < 0)
            assertTrue(git.repository.readDirCache().findEntry("pages/Old.md") < 0)
        }
    }

    @Test fun rejectsPathsAndSymlinksOutsideMirror() = fixture { root ->
        val history = LocalGraphHistory(root)
        for (path in listOf("../graph.sqlite", "pages/../../graph.sqlite", ".git/config", "pages/a\\b")) {
            assertThrows(IllegalArgumentException::class.java) { history.changed(listOf(path)) }
        }
        val outside = Files.createTempFile("deltos-outside-", ".txt")
        try {
            Files.createSymbolicLink(File(root, "pages/Link.md").toPath(), outside)
            history.changed(listOf("pages/Link.md"))
            assertThrows(IllegalStateException::class.java) { history.commit() }
        } finally { Files.deleteIfExists(outside) }
    }

    @Test fun staleGitLocksDoNotBlockTheAppWriter() = fixture { root ->
        File(root, "pages/Note.md").writeText("one")
        val history = LocalGraphHistory(root)
        history.changed(listOf("pages/Note.md"))
        history.commit()
        File(root, "pages/Note.md").writeText("two")
        history.changed(listOf("pages/Note.md"))
        File(root, ".git/index.lock").writeText("interrupted Git operation")
        File(root, ".git/refs/heads/main.lock").writeText("interrupted Git operation")
        assertNotNull(history.commit())
    }

    @Test fun missingIndexPreservesUnchangedNotesAndIgnoresUnreportedFiles() = fixture { root ->
        val history = LocalGraphHistory(root)
        File(root, "pages/A.md").writeText("A")
        File(root, "pages/B.md").writeText("B")
        File(root, "pages/.mirror-crash.tmp").writeText("temporary")
        history.changed(listOf("pages/A.md", "pages/B.md"))
        history.commit()
        File(root, ".git/index").delete()
        File(root, "pages/A.md").writeText("changed")
        history.changed(listOf("pages/A.md"), listOf("pages/A.md", "pages/B.md"))
        history.commit()
        Git.open(root).use { git ->
            val head = git.log().call().first()
            assertNotNull(TreeWalk.forPath(git.repository, "pages/B.md", head.tree))
            assertNull(TreeWalk.forPath(git.repository, "pages/.mirror-crash.tmp", head.tree))
            assertFalse(head.fullMessage.contains("B.md"))
        }
    }

    @Test fun rejectsSymlinkedObjectStorage() = fixture { root ->
        val history = LocalGraphHistory(root)
        File(root, "pages/A.md").writeText("A")
        history.changed(listOf("pages/A.md"))
        history.commit()
        val objects = File(root, ".git/objects")
        val moved = File(root, "moved-objects")
        assertTrue(objects.renameTo(moved))
        Files.createSymbolicLink(objects.toPath(), moved.toPath())
        assertThrows(IllegalStateException::class.java) { history.commit() }
    }

    @Test fun missingManagedFileIsNeverRecordedAsADeletion() = fixture { root ->
        val history = LocalGraphHistory(root)
        File(root, "pages/A.md").writeText("A")
        history.changed(listOf("pages/A.md"))
        history.commit()
        File(root, "pages/A.md").delete()
        history.changed(listOf("pages/A.md"), listOf("pages/A.md"))
        assertThrows(IllegalStateException::class.java) { history.commit() }
        Git.open(root).use { git -> assertEquals(1, git.log().call().count()) }
    }

    @Test fun inventoryControlsCaseOnlyRenameEvenWhenOldPathStillExists() = fixture { root ->
        val history = LocalGraphHistory(root)
        File(root, "pages/Note.md").writeText("same bytes")
        history.changed(listOf("pages/Note.md"))
        history.commit()
        // A hard link makes the old and new names both readable, as a case-only
        // alias would on shared storage. Content itself has not changed.
        Files.createLink(File(root, "pages/note.md").toPath(), File(root, "pages/Note.md").toPath())
        history.changed(listOf("pages/Note.md"), listOf("pages/note.md"))
        history.commit()
        Git.open(root).use { git ->
            val head = git.log().call().first()
            assertNull(TreeWalk.forPath(git.repository, "pages/Note.md", head.tree))
            assertNotNull(TreeWalk.forPath(git.repository, "pages/note.md", head.tree))
        }
    }
}
