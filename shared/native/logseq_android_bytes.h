#pragma once

#include <jni.h>
#include <stdint.h>
#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>

// JNI string functions use modified UTF-8. Keep standard UTF-8 length-delimited
// across the bridge, including supplementary characters and embedded NULs.
static jbyteArray android_bytes(JNIEnv *env, value text) {
  size_t length = caml_string_length(text);
  if (length > INT32_MAX) return NULL;
  jbyteArray bytes = (*env)->NewByteArray(env, (jsize)length);
  if (bytes != NULL && length > 0)
    (*env)->SetByteArrayRegion(env, bytes, 0, (jsize)length, (const jbyte *)String_val(text));
  return bytes;
}

static value android_response(JNIEnv *env, jbyteArray bytes, const char *error) {
  CAMLparam0();
  CAMLlocal1(result);
  jsize length = (*env)->GetArrayLength(env, bytes);
  result = caml_alloc_string(length);
  if (length > 0)
    (*env)->GetByteArrayRegion(env, bytes, 0, length, (jbyte *)Bytes_val(result));
  if ((*env)->ExceptionCheck(env)) {
    (*env)->ExceptionClear(env);
    result = caml_copy_string(error);
  }
  (*env)->DeleteLocalRef(env, bytes);
  CAMLreturn(result);
}
