#include <stdint.h>
#include <stdlib.h>
#include <string.h>

extern int im_sdk_message_listen_custom_messages(void*, void*, void*, void**);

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
__attribute__((visibility("default")))
int agent_pocket_listen_custom_messages(void* client, ap_dart_custom_cb_t dart_cb, void** out) {
  return im_sdk_message_listen_custom_messages(client, (void*)&ap_custom_trampoline, (void*)dart_cb, out);
}

__attribute__((visibility("default")))
void agent_pocket_free_custom_event(ap_custom_event_t* heap_ev) {
  free(heap_ev);
}
