#include <stdint.h>
#include <stdlib.h>
#include <string.h>

extern int im_sdk_message_listen_custom_messages(void*, void*, void*, void**);
extern uint64_t im_sdk_conversation_refresh_conversations(void*, void*, void*, void*);
extern int im_sdk_client_watch_connection(void*, void*, void*, void**);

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

// Matches im_sdk_conversation_state_t layout in include/im_sdk/conversation.h
typedef struct ap_conv_state_t {
  uint32_t struct_size;
  const char* conversation_id;
  const char* target_id;
  int conversation_type;
  int unread;
  int64_t last_read_seq;
  int64_t conv_max_seq;
  int64_t sync_cursor;
  int64_t updated_at_ms;
  int source;
  int state_fresh;
  int has_more;
  int pin;
} ap_conv_state_t;

typedef void (*ap_dart_conv_row_cb_t)(ap_conv_state_t* heap_row, void* user_data);

static void ap_conv_row_trampoline(const ap_conv_state_t* stack_row, void* user_data) {
  if (!stack_row || !user_data) return;
  ap_conv_state_t* heap_row = (ap_conv_state_t*)malloc(sizeof(ap_conv_state_t));
  if (!heap_row) return;
  memcpy(heap_row, stack_row, sizeof(ap_conv_state_t));
  ap_dart_conv_row_cb_t dart_cb = (ap_dart_conv_row_cb_t)user_data;
  dart_cb(heap_row, NULL);
}

__attribute__((visibility("default")))
uint64_t agent_pocket_refresh_conversations(void* client,
                                            ap_dart_conv_row_cb_t dart_row_cb,
                                            void* dart_done_cb) {
  return im_sdk_conversation_refresh_conversations(
      client, (void*)&ap_conv_row_trampoline, dart_done_cb, (void*)dart_row_cb);
}

__attribute__((visibility("default")))
void agent_pocket_free_conv_state(ap_conv_state_t* heap_row) {
  free(heap_row);
}

// Matches im_sdk_connection_snapshot_t layout in include/im_sdk/client.h
typedef struct ap_connection_snapshot_t {
  uint32_t struct_size;
  uint64_t session_epoch;
  uint64_t revision;
  int32_t availability;
  int32_t transport;
  int32_t phase;
  int32_t session_state;
  int32_t reconnect_active;
  int32_t reconnect_attempt;
  int64_t next_retry_at_ms;
  int32_t last_disconnect;
  char user_id[32];
} ap_connection_snapshot_t;

typedef void (*ap_dart_conn_watch_cb_t)(ap_connection_snapshot_t* heap_snap, void* user_data);

static void ap_conn_watch_trampoline(const ap_connection_snapshot_t* stack_snap, void* user_data) {
  if (!stack_snap || !user_data) return;
  ap_connection_snapshot_t* heap_snap =
      (ap_connection_snapshot_t*)malloc(sizeof(ap_connection_snapshot_t));
  if (!heap_snap) return;
  memcpy(heap_snap, stack_snap, sizeof(ap_connection_snapshot_t));
  ap_dart_conn_watch_cb_t dart_cb = (ap_dart_conn_watch_cb_t)user_data;
  dart_cb(heap_snap, NULL);
}

__attribute__((visibility("default")))
int agent_pocket_watch_connection(void* client, ap_dart_conn_watch_cb_t dart_cb, void** out) {
  return im_sdk_client_watch_connection(client, (void*)&ap_conn_watch_trampoline, (void*)dart_cb, out);
}

__attribute__((visibility("default")))
void agent_pocket_free_conn_snapshot(ap_connection_snapshot_t* heap_snap) {
  free(heap_snap);
}
