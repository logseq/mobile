#include <jni.h>
#include <stdlib.h>
#include <string.h>
#include <caml/mlvalues.h>

extern jint JNI_OnLoad(JavaVM *, void *);
static int failure_mode, exception_pending, saw_payload;
static const char payload[] = "文😀\0tail";
static const struct JNINativeInterface_ methods;
static JNIEnv environment = &methods;
static jint get_env(JavaVM *vm, void **env, jint version) {
  (void)vm; (void)version; *env = &environment; return JNI_OK;
}
static const struct JNIInvokeInterface_ vm_methods = { .GetEnv = get_env };
static JavaVM vm = &vm_methods;
static jclass find_class(JNIEnv *env, const char *name) {
  (void)env; (void)name; return (jclass)1;
}
static jobject global_ref(JNIEnv *env, jobject object) { (void)env; return object; }
static void delete_ref(JNIEnv *env, jobject object) { (void)env; (void)object; }
static jmethodID method_id(JNIEnv *env, jclass cls, const char *name, const char *signature) {
  (void)env; (void)cls; (void)signature;
  return (jmethodID)(strcmp(name, "call") == 0 ? 3L : 1L);
}
static jbyteArray new_bytes(JNIEnv *env, jsize length) {
  (void)env; (void)length;
  if (failure_mode == 1) { exception_pending = 1; return NULL; }
  return (jbyteArray)1;
}
static void set_bytes(JNIEnv *env, jbyteArray array, jsize start, jsize length, const jbyte *data) {
  (void)env; (void)array;
  if (failure_mode == 5) { exception_pending = 1; return; }
  if (start == 0 && length == sizeof(payload) - 1 && memcmp(data, payload, length) == 0)
    saw_payload = 1;
}
static jobject call_static(JNIEnv *env, jclass cls, jmethodID method, ...) {
  (void)env; (void)cls;
  /* CheckJNI rejects invoking Java with a pending allocation exception. */
  if (exception_pending) abort();
  (void)method;
  if (!saw_payload) abort();
  if (failure_mode == 3) { exception_pending = 1; return NULL; }
  return failure_mode == 4 ? NULL : (jobject)1;
}
static jboolean exception_check(JNIEnv *env) { (void)env; return exception_pending; }
static void exception_clear(JNIEnv *env) { (void)env; exception_pending = 0; }
static jsize array_length(JNIEnv *env, jarray array) {
  (void)env; (void)array;
  return sizeof(payload) - 1;
}
static void get_bytes(JNIEnv *env, jbyteArray array, jsize start, jsize length, jbyte *data) {
  (void)env; (void)array;
  if (failure_mode == 2) { exception_pending = 1; return; }
  if (start != 0 || length != sizeof(payload) - 1) abort();
  memcpy(data, payload, length);
}
static const struct JNINativeInterface_ methods = {
  .FindClass = find_class, .NewGlobalRef = global_ref, .DeleteLocalRef = delete_ref,
  .GetStaticMethodID = method_id, .NewByteArray = new_bytes,
  .SetByteArrayRegion = set_bytes, .GetArrayLength = array_length,
  .CallStaticObjectMethod = call_static, .ExceptionCheck = exception_check,
  .ExceptionClear = exception_clear, .GetByteArrayRegion = get_bytes
};
CAMLprim value test_jni_mode(value mode) {
  failure_mode = Int_val(mode); exception_pending = 0; saw_payload = 0;
  if (JNI_OnLoad(&vm, NULL) != JNI_VERSION_1_6) abort();
  return Val_unit;
}
CAMLprim value test_jni_exception_pending(value unit) {
  (void)unit; return Val_bool(exception_pending);
}
