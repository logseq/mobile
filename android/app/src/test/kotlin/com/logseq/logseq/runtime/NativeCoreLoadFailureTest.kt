package com.logseq.logseq.runtime

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

// Host JVM tests deliberately run without the Android native libraries.
class NativeCoreLoadFailureTest {
    @Test
    fun failedStartupCanBeDisposedAndReopened() {
        repeat(2) {
            val bridge = LogseqNativeBridge()
            assertThrows(LinkageError::class.java) { bridge.initialize() }
            bridge.close()
        }
    }

    @Test
    fun coldBackgroundRpcReportsUnavailableCoreAsAnException() {
        val failure = assertThrows(IllegalStateException::class.java) {
            runBlocking { LogseqNativeBridge().callCore("""{"apiVersion":1,"method":"snapshot","params":{}}""") }
        }
        assertTrue(generateSequence<Throwable>(failure) { it.cause }.any { it is LinkageError })
    }
}
