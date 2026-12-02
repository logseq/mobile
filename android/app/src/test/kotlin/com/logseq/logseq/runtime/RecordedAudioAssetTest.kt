package com.logseq.logseq.runtime

import java.util.UUID
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Test

class RecordedAudioAssetTest {
    private val recording = RecordedAudioAsset(
        uuid = "cdc135ee-a347-4dd1-a930-e8ee689c9fc2",
        title = "Recording.m4a",
        assetType = "m4a",
        size = 42,
        checksum = "checksum",
        localPath = "/tmp/recording.m4a",
    )

    @Test fun sendsTranscriptInTheSameAssetRequestWithADistinctStableId() {
        val request = JSONObject(recording.coreRequest("blank-block", "Spoken note")).getJSONObject("params")
        assertEquals("addAsset", request.getString("action"))
        val requestPayload = JSONObject(request.getString("payload"))
        assertEquals("blank-block", requestPayload.getString("targetBlockId"))
        assertEquals("Spoken note", requestPayload.getString("transcript"))
        val transcriptId = UUID.fromString(requestPayload.getString("transcriptUUID")).toString()
        assertNotEquals(recording.uuid, transcriptId)
        assertEquals(transcriptId, payload("Spoken note").getString("transcriptUUID"))
    }

    @Test fun omitsTranscriptMetadataForEmptyRecognition() {
        val payload = payload(" ")
        assertFalse(payload.has("transcript"))
        assertFalse(payload.has("transcriptUUID"))
    }

    private fun payload(transcript: String): JSONObject = JSONObject(
        JSONObject(recording.coreRequest("blank-block", transcript)).getJSONObject("params").getString("payload"),
    )
}
