package com.logseq.logseq

import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream
import org.json.JSONArray
import org.json.JSONObject

/** Streaming archive transport. Core snapshots must be complete before export. */
internal object GraphBackupArchive {
    private const val MANIFEST = "manifest.json"
    private const val FORMAT = "deltos-graph-backup-v1"
    private const val MAX_MANIFEST = 4 * 1024 * 1024
    private fun safePath(path: String): Boolean = path.isNotEmpty() && !path.startsWith('/') &&
        !path.contains('\u0000') && !path.contains('\\') && !path.contains(':') && path.split('/').none { it.isEmpty() || it == "." || it == ".." }
    private const val MAX_CHECKPOINT = 1024L * 1024
    private fun allowedPath(path: String): Boolean = safePath(path) &&
        (path in setOf("graph.sqlite", "projection.sqlite", "sync.checkpoint") ||
            (path.startsWith("Assets/") && path.split('/').size == 2))
    internal fun declaredTotal(sizes: Collection<Long>, usableSpace: Long): Long {
        var total = 0L
        sizes.forEach { size ->
            require(size >= 0 && size <= Long.MAX_VALUE - total) { "Backup size overflow" }
            total += size
        }
        require(total <= usableSpace) { "Insufficient space for backup restore" }
        return total
    }
    private fun digest(file: File): String {
        val hash = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input -> val buffer = ByteArray(65536); while (true) {
            val count = input.read(buffer); if (count < 0) break; hash.update(buffer, 0, count)
        } }
        return hash.digest().joinToString("") { "%02x".format(it) }
    }
    fun write(staging: File, output: OutputStream, graphId: String, name: String) {
        val root = staging.canonicalFile
        val files = root.walkTopDown().onEnter { require(!java.nio.file.Files.isSymbolicLink(it.toPath())); true }.filter { require(!java.nio.file.Files.isSymbolicLink(it.toPath())); it.isFile }.sortedBy { it.relativeTo(root).invariantSeparatorsPath }.toList()
        require(files.any { it.name == "graph.sqlite" }) { "Snapshot has no graph database" }
        val entries = JSONArray()
        files.forEach { file ->
            val path = file.relativeTo(root).invariantSeparatorsPath
            require(allowedPath(path) && file.canonicalPath.startsWith(root.path + File.separator))
            require(path != "sync.checkpoint" || file.length() <= MAX_CHECKPOINT) { "Backup checkpoint too large" }
            entries.put(JSONObject().put("path", path).put("size", file.length()).put("sha256", digest(file)))
        }
        val manifest = JSONObject().put("format", FORMAT).put("graphId", graphId).put("name", name).put("files", entries)
        val manifestBytes = manifest.toString().toByteArray(Charsets.UTF_8)
        require(manifestBytes.size <= MAX_MANIFEST) { "Backup manifest too large" }
        ZipOutputStream(output).use { zip ->
            zip.putNextEntry(ZipEntry(MANIFEST)); zip.write(manifestBytes); zip.closeEntry()
            files.forEach { file -> zip.putNextEntry(ZipEntry(file.relativeTo(root).invariantSeparatorsPath));
                file.inputStream().use { it.copyTo(zip, 65536) }; zip.closeEntry() }
        }
    }
    data class Imported(val directory: File, val originalGraphId: String, val name: String)
    /** Creates private staging only; never publishes or overwrites a graph. Caller owns cleanup. */
    fun read(input: InputStream, stagingParent: File): Imported {
        val directory = java.nio.file.Files.createTempDirectory(stagingParent.toPath(), "graph-restore-").toFile()
        directory.setReadable(false, false); directory.setWritable(false, false); directory.setExecutable(false, false)
        directory.setReadable(true, true); directory.setWritable(true, true); directory.setExecutable(true, true)
        try {
            ZipInputStream(input).use { zip ->
                val first = zip.nextEntry ?: error("Empty backup")
                require(first.name == MANIFEST && !first.isDirectory) { "Missing backup manifest" }
                val manifestBytes = java.io.ByteArrayOutputStream()
                val manifestBuffer = ByteArray(8192)
                while (true) {
                    val count = zip.read(manifestBuffer)
                    if (count < 0) break
                    require(manifestBytes.size() + count <= MAX_MANIFEST) { "Backup manifest too large" }
                    manifestBytes.write(manifestBuffer, 0, count)
                }
                val bytes = manifestBytes.toByteArray()
                require(bytes.size <= MAX_MANIFEST) { "Backup manifest too large" }
                val manifest = JSONObject(String(bytes, Charsets.UTF_8))
                require(manifest.getString("format") == FORMAT) { "Unsupported backup format" }
                val expected = linkedMapOf<String, Pair<Long, String>>()
                val entries = manifest.getJSONArray("files")
                for (index in 0 until entries.length()) {
                    val entry = entries.getJSONObject(index); val path = entry.getString("path")
                    val size = entry.getLong("size"); val sha = entry.getString("sha256")
                    require(allowedPath(path) && size >= 0 && sha.matches(Regex("[0-9a-f]{64}"))) { "Invalid manifest entry" }
                    require(path != "sync.checkpoint" || size <= MAX_CHECKPOINT) { "Backup checkpoint too large" }
                    require(expected.put(path, size to sha) == null) { "Duplicate manifest entry" }
                }
                require(expected.containsKey("graph.sqlite") && expected.containsKey("sync.checkpoint")) { "Incomplete backup" }
                declaredTotal(expected.values.map { it.first }, directory.usableSpace)
                val seen = hashSetOf<String>()
                while (true) {
                    val entry = zip.nextEntry ?: break
                    val path = entry.name; require(allowedPath(path) && !entry.isDirectory && seen.add(path)) { "Invalid archive entry" }
                    val (size, sha) = expected[path] ?: error("Unexpected archive entry: $path")
                    val target = File(directory, path)
                    require(target.canonicalPath.startsWith(directory.canonicalPath + File.separator))
                    val parent = requireNotNull(target.parentFile)
                    require(parent.isDirectory || parent.mkdirs())
                    val hash = MessageDigest.getInstance("SHA-256"); var written = 0L
                    target.outputStream().use { out -> val buffer = ByteArray(65536); while (true) {
                        val count = zip.read(buffer); if (count < 0) break
                        require(count.toLong() <= size - written) { "Entry exceeds declared size" }; written += count; require(written <= size) { "Entry exceeds declared size" }
                        hash.update(buffer, 0, count); out.write(buffer, 0, count)
                    } }
                    require(written == size && hash.digest().joinToString("") { "%02x".format(it) } == sha) { "Backup integrity check failed: $path" }
                }
                require(seen == expected.keys) { "Backup files missing" }
                return Imported(directory, manifest.getString("graphId"), manifest.getString("name"))
            }
        } catch (error: Throwable) { directory.deleteRecursively(); throw error }
    }
}
