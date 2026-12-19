package com.logseq.logseq.ui

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.Image
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import com.logseq.logseq.AccountProfile
import com.logseq.logseq.ProfilePhotoEdit
import com.logseq.logseq.runtime.GraphProfile
import com.logseq.logseq.runtime.GraphProfileActions
import com.logseq.logseq.R
import com.logseq.logseq.ProfileAvatarCache
import java.io.ByteArrayOutputStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@OptIn(ExperimentalMaterial3Api::class)
@Composable internal fun AccountProfileSheet(
    readProfile: suspend () -> AccountProfile,
    updateProfile: suspend (String, ProfilePhotoEdit) -> Unit,
    graphActions: GraphProfileActions? = null,
    dismiss: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var name by remember { mutableStateOf("") }
    var graphSelected by remember { mutableStateOf(false) }
    var graph by remember { mutableStateOf<GraphProfile?>(null) }
    var hidePhoto by remember { mutableStateOf(false) }
    var account by remember { mutableStateOf(AccountProfile("", null)) }
    var originalPhoto by remember { mutableStateOf<Bitmap?>(null) }
    var photo by remember { mutableStateOf<ProfilePhotoEdit>(ProfilePhotoEdit.Unchanged) }
    var loading by remember { mutableStateOf(true) }
    var saving by remember { mutableStateOf(false) }
    var processing by remember { mutableStateOf(false) }
    var loadFailed by remember { mutableStateOf(false) }
    var error by remember { mutableIntStateOf(0) }
    var photoJob by remember { mutableStateOf<Job?>(null) }

    suspend fun load() {
        loading = true
        loadFailed = false
        error = 0
        try {
            if (graphSelected) {
                val profile = checkNotNull(graphActions).read()
                graph = profile
                name = profile.displayName
                hidePhoto = profile.hidePhoto
            } else {
                val profile = readProfile()
                account = profile
                name = profile.fullName
                originalPhoto = profile.photo?.let { withContext(Dispatchers.IO) { ProfileAvatarCache.image(context, it) } }
            }
        } catch (failure: CancellationException) {
            throw failure
        } catch (_: Exception) {
            loadFailed = true
            error = R.string.account_profile_load_failed
        } finally {
            loading = false
        }
    }
    LaunchedEffect(graphSelected) { load() }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        photoJob?.cancel()
        photoJob = scope.launch {
            processing = true
            error = 0
            try {
                photo = ProfilePhotoEdit.Replace(withContext(Dispatchers.IO) { compressPhoto(context.contentResolver, uri) })
            } catch (failure: CancellationException) {
                throw failure
            } catch (_: Exception) {
                error = R.string.account_profile_photo_failed
            } finally {
                processing = false
            }
        }
    }

    val changed = if (graphSelected) graph?.let { name.trim() != it.displayName.trim() || hidePhoto != it.hidePhoto } == true
        else name.trim() != account.fullName.trim() || photo != ProfilePhotoEdit.Unchanged
    ModalBottomSheet(onDismissRequest = { if (!saving) dismiss() }, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
                Text(stringResource(R.string.account_profile_edit), style = MaterialTheme.typography.titleLarge)
                TextButton(onClick = dismiss, enabled = !saving) { Text(stringResource(android.R.string.cancel)) }
            }
            if (graphActions != null) {
                SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
                    listOf(R.string.account_profile_account, R.string.account_profile_graph).forEachIndexed { index, title ->
                        SegmentedButton(
                            selected = graphSelected == (index == 1),
                            enabled = !saving && !processing && !loading && (loadFailed || !changed),
                            shape = SegmentedButtonDefaults.itemShape(index, 2),
                            onClick = {
                                if (graphSelected != (index == 1)) {
                                    loading = true
                                    graphSelected = index == 1
                                }
                            },
                        ) { Text(stringResource(title)) }
                    }
                }
            }
            Text(stringResource(if (graphSelected) R.string.account_profile_graph_help else R.string.account_profile_help),
                style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (loading) CircularProgressIndicator()
            else if (loadFailed) {
                TextButton(onClick = { scope.launch { load() } }) { Text(stringResource(R.string.account_profile_retry)) }
            } else {
                if (graphSelected) {
                    Row(Modifier.fillMaxWidth().testTag("switch.graph.hide-photo")
                        .toggleable(hidePhoto, enabled = !saving, role = Role.Switch) { hidePhoto = it },
                        verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(R.string.account_profile_hide_photo), Modifier.weight(1f))
                        Switch(checked = hidePhoto, onCheckedChange = null, enabled = !saving)
                    }
                } else {
                    val preview = remember(photo, originalPhoto) {
                        when (val edit = photo) {
                            ProfilePhotoEdit.Unchanged -> originalPhoto
                            ProfilePhotoEdit.Remove -> null
                            is ProfilePhotoEdit.Replace -> BitmapFactory.decodeByteArray(edit.bytes, 0, edit.bytes.size)
                        }
                    }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        TextButton(enabled = !saving && !processing, onClick = {
                            picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                        }) {
                            if (preview != null) Image(preview.asImageBitmap(), null, Modifier.size(44.dp).clip(CircleShape), contentScale = ContentScale.Crop)
                            else Surface(Modifier.size(44.dp), shape = CircleShape, color = MaterialTheme.colorScheme.secondaryContainer) {
                                Box(contentAlignment = Alignment.Center) { Text(name.take(1).uppercase()) }
                            }
                            Spacer(Modifier.width(12.dp))
                            Text(stringResource(R.string.account_profile_change_photo))
                        }
                        if (photo is ProfilePhotoEdit.Replace || (photo == ProfilePhotoEdit.Unchanged && !account.photo.isNullOrBlank())) {
                            TextButton(enabled = !saving && !processing, onClick = {
                                photo = if (account.photo.isNullOrBlank()) ProfilePhotoEdit.Unchanged else ProfilePhotoEdit.Remove
                            }) { Text(stringResource(R.string.account_profile_remove_photo)) }
                        }
                    }
                }
                TextField(value = name, onValueChange = { name = it }, modifier = Modifier.fillMaxWidth().testTag(if (graphSelected) "field.graph.name" else "field.account.full-name"),
                    label = { Text(stringResource(if (graphSelected) R.string.account_profile_display_name else R.string.account_profile_full_name)) }, singleLine = true,
                    enabled = !saving, keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words))
                Button(
                    enabled = !processing && !saving && changed && name.codePointCount(0, name.length) <= 80,
                    onClick = {
                        scope.launch {
                            saving = true
                            error = 0
                            try {
                                if (graphSelected) checkNotNull(graphActions).save(checkNotNull(graph).copy(displayName = name.trim(), hidePhoto = hidePhoto))
                                else updateProfile(name.trim(), photo)
                                dismiss()
                            } catch (failure: CancellationException) {
                                throw failure
                            } catch (_: Exception) {
                                error = R.string.account_profile_save_failed
                            } finally {
                                saving = false
                            }
                        }
                    },
                ) { Text(stringResource(R.string.account_profile_save)) }
            }
            if (error != 0) Text(stringResource(error), color = MaterialTheme.colorScheme.error)
        }
    }
}

private fun compressPhoto(resolver: ContentResolver, uri: Uri): ByteArray {
    val photo = ImageDecoder.decodeBitmap(ImageDecoder.createSource(resolver, uri)) { decoder, info, _ ->
        decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        val longest = maxOf(info.size.width, info.size.height)
        if (longest > 512) decoder.setTargetSize(
            maxOf(1, info.size.width.toLong().times(512).div(longest).toInt()),
            maxOf(1, info.size.height.toLong().times(512).div(longest).toInt()),
        )
    }
    return compressProfilePhoto(photo)
}

internal fun compressProfilePhoto(photo: Bitmap): ByteArray {
    val longest = maxOf(photo.width, photo.height)
    for (size in listOf(512, 448, 384)) {
        val resized = if (size >= longest) photo else Bitmap.createScaledBitmap(photo,
            maxOf(1, photo.width * size / longest), maxOf(1, photo.height * size / longest), true)
        for (quality in listOf(90, 82, 74)) {
            val bytes = ByteArrayOutputStream()
            if (resized.compress(Bitmap.CompressFormat.JPEG, quality, bytes) && bytes.size() <= 128 * 1024) return bytes.toByteArray()
        }
    }
    error("The photo exceeds the avatar upload limit")
}
