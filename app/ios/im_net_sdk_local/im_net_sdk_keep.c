#include <stdint.h>
#include <stdlib.h>
#include <string.h>

// Keep required C ABI symbols from libim_net_sdk.a visible to Dart DynamicLibrary.process().
extern int im_sdk_client_version(char*, uint32_t);
extern int im_sdk_client_set_log_level(int32_t);
extern int im_sdk_client_set_storage_directory(const char*, const char*);
extern int im_sdk_client_clear_nav_sources(void);
extern int im_sdk_client_add_nav_source(const char*, const char*, int);
extern int im_sdk_client_init(const char*, const char*);
extern void* im_sdk_client_create(void);
extern void im_sdk_client_shutdown(void*);
extern void im_sdk_client_destroy(void*);
extern void im_sdk_client_free_callback_buffer(void*);
extern void im_sdk_client_unlisten(void*, void*);
extern uint64_t im_sdk_client_connect(void*, int64_t, void*, void*);
extern uint64_t im_sdk_client_disconnect(void*, void*, void*);
extern uint64_t im_sdk_user_create_user(void*, const char*, const char*, const char*, const char*, const char*, int64_t, void*, void*);
extern uint64_t im_sdk_user_sign_in(void*, const char*, const char*, int64_t, void*, void*);
extern uint64_t im_sdk_user_logout(void*, void*, void*);
extern uint64_t im_sdk_user_update_settings(void*, const void*, int64_t, void*, void*);
extern int im_sdk_message_listen_custom_messages(void*, void*, void*, void**);
extern uint64_t im_sdk_message_send_custom(void*, const char*, int32_t, const char*, const char*, const char*, const void*, uint32_t, int64_t, void*, void*);
extern uint64_t im_sdk_message_pull_messages(void*, const void*, uint32_t, int32_t, int64_t, void*, void*);
extern int im_sdk_message_decode_custom(const uint8_t*, uint32_t, char**, char**);

// Matches im_sdk_custom_message_event_t layout in include/im_sdk/message.h
typedef struct ap_custom_event_t {
  uint32_t struct_size;
  const char* message_id;
  const char* conversation_id;
  const char* client_nonce;
  const char* sender_user_id;
  const char* target_id;
  int direction;
  int32_t conversation_type;
  const char* custom_data;
  const char* ext;
  int64_t server_seq;
  int64_t created_at_ms;
  int is_persistent;
} ap_custom_event_t;

typedef void (*ap_dart_custom_cb_t)(ap_custom_event_t* heap_ev, void* user_data);

static void ap_custom_trampoline(const ap_custom_event_t* stack_ev, void* user_data) {
  if (!stack_ev || !user_data) return;
  ap_custom_event_t* heap_ev = (ap_custom_event_t*)malloc(sizeof(ap_custom_event_t));
  if (!heap_ev) return;
  memcpy(heap_ev, stack_ev, sizeof(ap_custom_event_t));
  ap_dart_custom_cb_t dart_cb = (ap_dart_custom_cb_t)user_data;
  dart_cb(heap_ev, NULL);
}

// Heap-copies the stack-allocated event struct before invoking Dart NativeCallable.listener.
int agent_pocket_listen_custom_messages(void* client, ap_dart_custom_cb_t dart_cb, void** out) {
  return im_sdk_message_listen_custom_messages(client, (void*)&ap_custom_trampoline, (void*)dart_cb, out);
}

void agent_pocket_free_custom_event(ap_custom_event_t* heap_ev) {
  free(heap_ev);
}

__attribute__((used)) void* agent_pocket_keep_im_sdk_symbols(void) {
  static void* const syms[] = {
      (void*)&im_sdk_client_version,
      (void*)&im_sdk_client_set_log_level,
      (void*)&im_sdk_client_set_storage_directory,
      (void*)&im_sdk_client_clear_nav_sources,
      (void*)&im_sdk_client_add_nav_source,
      (void*)&im_sdk_client_init,
      (void*)&im_sdk_client_create,
      (void*)&im_sdk_client_shutdown,
      (void*)&im_sdk_client_destroy,
      (void*)&im_sdk_client_free_callback_buffer,
      (void*)&im_sdk_client_unlisten,
      (void*)&im_sdk_client_connect,
      (void*)&im_sdk_client_disconnect,
      (void*)&im_sdk_user_create_user,
      (void*)&im_sdk_user_sign_in,
      (void*)&im_sdk_user_logout,
      (void*)&im_sdk_user_update_settings,
      (void*)&im_sdk_message_listen_custom_messages,
      (void*)&im_sdk_message_send_custom,
      (void*)&im_sdk_message_pull_messages,
      (void*)&im_sdk_message_decode_custom,
      (void*)&agent_pocket_listen_custom_messages,
      (void*)&agent_pocket_free_custom_event,
  };
  return (void*)syms;
}
