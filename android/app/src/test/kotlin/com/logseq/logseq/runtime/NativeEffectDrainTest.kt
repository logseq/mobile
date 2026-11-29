package com.logseq.logseq.runtime

import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class NativeEffectDrainTest {
    @Test fun outlinerReturnAppliesItsProjectionAndAcknowledgementTogether() = runBlocking {
        val pending = ArrayDeque(listOf(
            """{"effect":{"id":1,"kind":"return-outliner-editor","text":""},"patch":""}""",
            """{"effect":{"id":2,"kind":"return-outliner-editor","text":""},"patch":""}""",
            """{"effect":{"id":3,"kind":"other","text":""},"patch":""}""",
        ))
        val calls = mutableListOf<String>()
        val runtime = object : NativeEffectRuntime {
            override suspend fun takeEffect() = pending.removeFirstOrNull().orEmpty()
            override suspend fun resolveEffect(id: Long, succeeded: Boolean, message: String): String {
                calls += "resolve $id $succeeded"
                return ""
            }
            override suspend fun applySnapshot(response: String): String {
                calls += "apply $response"
                return ""
            }
            override suspend fun completeEffectWithResponse(id: Long, response: String): String {
                calls += "commit $id $response"
                return ""
            }
            override suspend fun applyHostUpdate(kind: String, payload: String) = ""
        }
        val drain = NativeEffectDrain(
            runtime,
            execute = { effect ->
                if (effect.id == 2L) NativeEffectResolution.Failure("rejected")
                else NativeEffectResolution.CoreResponse("response ${effect.id}")
            },
            applyPatch = {},
            afterCoreResponseApplied = { calls += "deliver $it" },
        )

        drain.drain(this)

        assertEquals(listOf(
            "commit 1 response 1",
            "deliver response 1",
            "resolve 2 false",
            "apply response 3",
            "deliver response 3",
            "resolve 3 true",
        ), calls)
    }

    @Test fun failedDrainDoesNotStrandLaterEffects() = runBlocking {
        val pending = ArrayDeque(listOf(
            """{"effect":{"id":1,"kind":"test","text":""},"patch":""}""",
            """{"effect":{"id":2,"kind":"test","text":""},"patch":""}""",
        ))
        val runtime = object : NativeEffectRuntime {
            override suspend fun takeEffect() = pending.removeFirstOrNull().orEmpty()
            override suspend fun resolveEffect(id: Long, succeeded: Boolean, message: String) = ""
            override suspend fun applySnapshot(response: String) = ""
            override suspend fun completeEffectWithResponse(id: Long, response: String) = ""
            override suspend fun applyHostUpdate(kind: String, payload: String) = ""
        }
        val delivered = mutableListOf<Long>()
        val drain = NativeEffectDrain(runtime, { effect ->
            check(effect.id != 1L) { "Execution failed" }
            delivered.add(effect.id)
            NativeEffectResolution.Discard()
        }, {})
        assertTrue(runCatching { drain.drain(this) }.isFailure)

        val retry = async(start = CoroutineStart.UNDISPATCHED) { drain.drain(this@runBlocking) }
        val finished = retry.isCompleted
        if (!finished) retry.cancelAndJoin()
        assertTrue("Later effects must not wait on a failed drain", finished)
        retry.await()
        assertEquals(listOf(2L), delivered)
    }

    @Test fun requestDuringEmptyTakeIsNotStranded() = runBlocking {
        val pending = ArrayDeque<String>()
        lateinit var drain: NativeEffectDrain
        var takes = 0
        val runtime = object : NativeEffectRuntime {
            override suspend fun takeEffect(): String {
                takes++
                if (takes == 1) {
                    // An event queues an effect after this take already read the queue.
                    pending.add("""{"effect":{"id":3,"kind":"test","text":""},"patch":""}""")
                    launch { drain.drain(this@runBlocking) }
                    yield()
                    return ""
                }
                return pending.removeFirstOrNull().orEmpty()
            }
            override suspend fun resolveEffect(id: Long, succeeded: Boolean, message: String) = ""
            override suspend fun applySnapshot(response: String) = ""
            override suspend fun completeEffectWithResponse(id: Long, response: String) = ""
            override suspend fun applyHostUpdate(kind: String, payload: String) = ""
        }
        val delivered = mutableListOf<Long>()
        drain = NativeEffectDrain(runtime, { effect ->
            delivered.add(effect.id)
            NativeEffectResolution.Discard()
        }, {})
        drain.drain(this)
        assertEquals(listOf(3L), delivered)
    }

    @Test fun backgroundMaintenanceYieldsToQueuedCoreWork() = runBlocking {
        val pending = ArrayDeque(listOf(
            """{"effect":{"id":1,"kind":"maintain-search-index","text":""},"patch":""}""",
            """{"effect":{"id":2,"kind":"maintain-search-index","text":""},"patch":""}""",
        ))
        val events = mutableListOf<String>()
        var queuedInteractiveWork = false
        val runtime = object : NativeEffectRuntime {
            override suspend fun takeEffect() = pending.removeFirstOrNull().orEmpty()
            override suspend fun resolveEffect(id: Long, succeeded: Boolean, message: String) = ""
            override suspend fun applySnapshot(response: String) = ""
            override suspend fun completeEffectWithResponse(id: Long, response: String) = ""
            override suspend fun applyHostUpdate(kind: String, payload: String) = ""
        }
        val drain = NativeEffectDrain(runtime, { effect ->
            events += "effect ${effect.id}"
            if (!queuedInteractiveWork) {
                queuedInteractiveWork = true
                launch { events += "interactive" }
            }
            NativeEffectResolution.Discard()
        }, {})

        drain.drain(this)

        assertEquals(listOf("effect 1", "interactive", "effect 2"), events)
    }
}
