package com.logseq.logseq

import java.io.File
import java.io.FileOutputStream
import java.nio.channels.FileChannel
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.nio.file.StandardOpenOption
import org.eclipse.jgit.dircache.DirCache
import org.eclipse.jgit.dircache.DirCacheEditor
import org.eclipse.jgit.dircache.DirCacheEntry
import org.eclipse.jgit.lib.CommitBuilder
import org.eclipse.jgit.lib.Constants
import org.eclipse.jgit.lib.FileMode
import org.eclipse.jgit.lib.PersonIdent
import org.eclipse.jgit.revwalk.RevWalk
import org.eclipse.jgit.storage.file.FileRepositoryBuilder
import org.eclipse.jgit.util.FS

/** Single-writer local history of the core's explicitly managed derived files. */
internal class LocalGraphHistory(private val directory: File) {
    companion object {
        init {
            // Android has no JMX platform server. Configure this before JGit
            // opens its first object database, including in unoptimized builds.
            org.eclipse.jgit.storage.file.WindowCacheConfig().apply {
                setExposeStatsViaJmx(false)
            }.install()
        }
    }
    private val pending = linkedSetOf<String>()
    private var inventory = emptySet<String>()

    fun changed(paths: Collection<String>, files: Collection<String> = paths) {
        (paths + files).forEach(::requireManagedPath)
        pending.addAll(paths)
        inventory = files.toSet()
    }

    fun commit(): String? {
        check(directory.isDirectory) { "The Markdown mirror is not available" }
        check(!Files.isSymbolicLink(directory.toPath())) { "The mirror must be a directory" }
        val gitDirectory = File(directory, ".git")
        check(!Files.isSymbolicLink(gitDirectory.toPath())) { "The history directory is a symbolic link" }
        check(gitDirectory.isDirectory || gitDirectory.mkdir()) { "Could not create local history" }
        validateRepository(gitDirectory)
        // Unlike Git's persistent lockfiles, this kernel lock is released even
        // when Android terminates the process halfway through publication.
        FileChannel.open(File(gitDirectory, "deltos-writer.lock").toPath(),
            StandardOpenOption.CREATE, StandardOpenOption.WRITE).use { channel ->
            val lock = channel.tryLock() ?: error("Another history writer is active")
            lock.use {
                validateRepository(gitDirectory)
                File(gitDirectory, "objects").mkdirs()
                File(gitDirectory, "refs/heads").mkdirs()
                val headFile = File(gitDirectory, "HEAD")
                if (!headFile.exists()) atomic(headFile, "ref: refs/heads/main\n".toByteArray())
                check(headFile.readText().trim() == "ref: refs/heads/main") { "History is on an unsupported branch" }
                val configFile = File(gitDirectory, "config")
                if (!configFile.exists()) atomic(configFile, "[core]\n repositoryformatversion = 0\n bare = false\n filemode = false\n fsyncObjectFiles = true\n fsyncRefFiles = true\n".toByteArray())
                FileRepositoryBuilder().setGitDir(gitDirectory).setWorkTree(directory).build().use { repository ->
                    repository.config.setBoolean("core", null, "fsyncObjectFiles", true)
                    val parent = repository.resolve(Constants.HEAD)
                    val oldTree = parent?.let { RevWalk(repository).use { walk -> walk.parseCommit(it).tree.id } }
                    // HEAD is the baseline. A missing or externally staged index
                    // can neither delete unrelated notes nor introduce files.
                    val index = if (oldTree == null) DirCache.newInCore()
                        else repository.newObjectReader().use { DirCache.read(it, oldTree) }
                    val oldPaths = (0 until index.entryCount).map { index.getEntry(it).pathString }.toSet()
                    val paths = (pending + (inventory - oldPaths) + (oldPaths - inventory)).toList()
                    repository.newObjectInserter().use { inserter ->
                        val editor = index.editor()
                        val actualChanges = mutableListOf<String>()
                        for (path in paths) {
                            requireManagedPath(path)
                            val oldEntry = index.getEntry(path)
                            if (path !in inventory) {
                                if (oldEntry != null) { editor.add(DirCacheEditor.DeletePath(path)); actualChanges.add(path) }
                            } else {
                                val file = safeFile(path)
                                check(file.exists()) { "A managed mirror file is missing: $path. Regenerate the mirror before saving history." }
                                check(file.isFile) { "A mirror file is not a regular file" }
                                val blob = file.inputStream().use { inserter.insert(Constants.OBJ_BLOB, file.length(), it) }
                                if (oldEntry == null || oldEntry.objectId != blob) actualChanges.add(path)
                                editor.add(object : DirCacheEditor.PathEdit(path) {
                                    override fun apply(entry: DirCacheEntry) {
                                        entry.fileMode = FileMode.REGULAR_FILE
                                        entry.setObjectId(blob)
                                        entry.setLength(file.length())
                                    }
                                })
                            }
                        }
                        editor.finish()
                        val tree = index.writeTree(inserter)
                        var commitId: org.eclipse.jgit.lib.ObjectId? = null
                        if (oldTree != tree) {
                            val identity = PersonIdent("Deltos", "local@deltos.invalid")
                            val commit = CommitBuilder().apply {
                                setTreeId(tree)
                                if (parent != null) setParentId(parent)
                                author = identity
                                committer = identity
                                message = "Update notes\n\n" + actualChanges.joinToString("\n")
                            }
                            commitId = inserter.insert(commit)
                        }
                        inserter.flush()
                        checkNotNull(File(gitDirectory, "objects").listFiles()) { "Could not list history objects" }
                            .filter { it.name.matches(Regex("[0-9a-f]{2}")) && it.isDirectory }
                            .forEach { syncDirectory(it) }
                        syncDirectory(File(gitDirectory, "objects"))
                        // Write a fresh index using an app-owned temporary name.
                        // Persistent index.lock/main.lock files never block recovery.
                        val temp = File(gitDirectory, ".deltos-index-${java.util.UUID.randomUUID()}")
                        try {
                            val diskIndex = DirCache.lock(temp, FS.DETECTED)
                            try {
                                val builder = diskIndex.builder()
                                for (i in 0 until index.entryCount) builder.add(DirCacheEntry(index.getEntry(i)))
                                builder.finish()
                                diskIndex.write()
                                check(diskIndex.commit()) { "Could not save local history index" }
                            } finally { diskIndex.unlock() }
                            FileChannel.open(temp.toPath(), StandardOpenOption.WRITE).use { it.force(true) }
                            if (commitId != null) {
                                check(repository.resolve(Constants.HEAD) == parent) { "History changed during saving" }
                                atomic(File(gitDirectory, "refs/heads/main"), (commitId.name + "\n").toByteArray())
                            }
                            Files.move(temp.toPath(), File(gitDirectory, "index").toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
                            // Repeat these on retries even when HEAD already has
                            // the new tree, so an earlier interrupted fsync heals.
                            syncDirectory(File(gitDirectory, "refs/heads"))
                            syncDirectory(File(gitDirectory, "refs"))
                            syncDirectory(gitDirectory)
                            syncDirectory(directory)
                        } finally {
                            temp.delete()
                            File(temp.path + ".lock").delete()
                        }
                        pending.removeAll(paths.toSet())
                        return commitId?.name
                    }
                }
            }
        }
    }

    private fun safeFile(path: String): File {
        requireManagedPath(path)
        val file = File(directory, path)
        check(file.canonicalFile.toPath().startsWith(directory.canonicalFile.toPath())) { "A history path escapes the mirror" }
        var current: File? = file
        while (current != null) {
            check(!Files.isSymbolicLink(current.toPath())) { "A history path is a symbolic link" }
            if (current == directory) break
            current = current.parentFile
        }
        return file
    }

    private fun validateRepository(git: File) {
        val paths = listOf("objects", "objects/info", "objects/pack", "refs", "refs/heads", "refs/heads/main",
            "logs", "logs/refs", "logs/refs/heads", "logs/refs/heads/main", "HEAD", "config", "index", "packed-refs", "deltos-writer.lock")
        paths.forEach { check(!Files.isSymbolicLink(File(git, it).toPath())) { "A history metadata path is a symbolic link" } }
        val objects = File(git, "objects")
        (if (objects.exists()) checkNotNull(objects.listFiles()) { "Could not inspect history objects" } else emptyArray()).forEach {
            check(!Files.isSymbolicLink(it.toPath())) { "A history object directory is a symbolic link" }
        }
        check(!File(git, "commondir").exists() && !File(git, "objects/info/alternates").exists()) { "History uses an external object directory" }
    }

    private fun atomic(file: File, bytes: ByteArray) {
        val temp = File.createTempFile(".deltos-", ".tmp", file.parentFile)
        try {
            FileOutputStream(temp).use { it.write(bytes); it.fd.sync() }
            Files.move(temp.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        } finally { temp.delete() }
    }

    private fun syncDirectory(directory: File) {
        if (android.os.Build.VERSION.SDK_INT >= 21) {
            try {
                val descriptor = android.system.Os.open(directory.path,
                    android.system.OsConstants.O_RDONLY, 0)
                try { android.system.Os.fsync(descriptor) }
                finally { android.system.Os.close(descriptor) }
            } catch (error: android.system.ErrnoException) {
                if (error.errno !in setOf(android.system.OsConstants.EINVAL,
                        android.system.OsConstants.EOPNOTSUPP, android.system.OsConstants.ENOSYS)) throw error
                // Some Android shared-storage filesystems do not support
                // directory fsync. File contents are still synced explicitly.
            }
        } else FileChannel.open(directory.toPath(), StandardOpenOption.READ).use { it.force(true) }
    }

    private fun requireManagedPath(path: String) = require(path.split('/').let { parts ->
        parts.size == 2 && parts.first() in setOf("pages", "journals", "assets") &&
            parts.none { it.isEmpty() || it == "." || it == ".." || it.contains('\\') || it.contains('\u0000') }
    }) { "Invalid mirror history path" }
}
