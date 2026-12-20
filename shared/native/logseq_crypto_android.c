#include "logseq_android_bytes.h"
#include <caml/threads.h>

static jclass crypto_class;
static jmethodID crypto_call_method;

extern JavaVM *logseq_android_java_vm(void);

int logseq_crypto_jni_init(JNIEnv *env) {
  jclass local_class = (*env)->FindClass(env, "com/logseq/logseq/AndroidE2EECrypto");
  if (local_class == NULL) return 0;
  crypto_class = (*env)->NewGlobalRef(env, local_class);
  (*env)->DeleteLocalRef(env, local_class);
  if (crypto_class == NULL) return 0;
  crypto_call_method = (*env)->GetStaticMethodID(
    env,
    crypto_class,
    "call",
    "([B)[B"
  );
  return crypto_call_method != NULL;
}

#define CRYPTO_ERROR(message) "{\"ok\":false,\"error\":\"" message "\"}"

CAMLprim value logseq_crypto_call(value request) {
  CAMLparam1(request);
  CAMLlocal1(result);
  JavaVM *java_vm = logseq_android_java_vm();
  JNIEnv *env = NULL;
  int attached = 0;

  if (java_vm == NULL)
    CAMLreturn(caml_copy_string(CRYPTO_ERROR("Android JVM is unavailable")));
  if ((*java_vm)->GetEnv(java_vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) {
    if ((*java_vm)->AttachCurrentThread(java_vm, &env, NULL) != JNI_OK)
      CAMLreturn(caml_copy_string(CRYPTO_ERROR("Could not attach Android crypto thread")));
    attached = 1;
  }

  jbyteArray java_request = android_bytes(env, request);
  if (java_request == NULL || (*env)->ExceptionCheck(env)) {
    (*env)->ExceptionClear(env);
    result = caml_copy_string(CRYPTO_ERROR("Android crypto argument allocation failed"));
  } else {
    // Java owns the request bytes while the OCaml runtime lock is released.
    caml_enter_blocking_section();
    jbyteArray response = (jbyteArray)(*env)->CallStaticObjectMethod(
      env, crypto_class, crypto_call_method, java_request);
    caml_leave_blocking_section();
    if ((*env)->ExceptionCheck(env)) {
      (*env)->ExceptionClear(env);
      result = caml_copy_string(CRYPTO_ERROR("Android crypto threw an exception"));
    } else if (response == NULL) {
      result = caml_copy_string(CRYPTO_ERROR("Android crypto returned no response"));
    } else {
      result = android_response(env, response, CRYPTO_ERROR("Android crypto response allocation failed"));
    }
  }
  if (java_request != NULL) (*env)->DeleteLocalRef(env, java_request);
  if (attached) (*java_vm)->DetachCurrentThread(java_vm);
  CAMLreturn(result);
}
