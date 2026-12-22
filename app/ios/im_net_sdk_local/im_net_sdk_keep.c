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
extern int im_sdk_client_watch_connection(void*, void*, void*, void**);
extern uint64_t im_sdk_client_ensure_connection(void*, int32_t, int64_t, void*, void*);
extern int im_sdk_client_set_system_network_available(void*, int32_t);
extern int im_sdk_client_logged_in_user(void*, char*, uint32_t);
extern void im_sdk_client_cancel(void*, uint64_t);
extern void im_sdk_client_cancel_request(void*, uint64_t);
extern uint64_t im_sdk_client_open_user_db(void*, const char*, const char*, void*, void*);
extern uint64_t im_sdk_client_close_user_db(void*, void*, void*);
extern int im_sdk_client_has_user_db(void*);
extern uint64_t im_sdk_user_create_user(void*, const char*, const char*, const char*, const char*, const char*, int64_t, void*, void*);
extern uint64_t im_sdk_user_sign_in(void*, const char*, const char*, int64_t, void*, void*);
extern uint64_t im_sdk_user_auth_token(void*, const char*, int64_t, void*, void*);
extern uint64_t im_sdk_user_refresh_token(void*, const char*, const char*, int64_t, void*, void*);
extern uint64_t im_sdk_user_logout(void*, void*, void*);
extern uint64_t im_sdk_user_update_settings(void*, const void*, int64_t, void*, void*);
extern int im_sdk_message_listen_custom_messages(void*, void*, void*, void**);
extern uint64_t im_sdk_message_send_custom(void*, const char*, int32_t, const char*, const char*, const char*, const void*, uint32_t, int64_t, void*, void*);
extern int im_sdk_message_cancel_send(void*, const char*);
extern uint64_t im_sdk_message_resend(void*, const char*, int64_t, void*, void*);
extern uint64_t im_sdk_message_recall(void*, const char*, int64_t, void*, void*);
extern uint64_t im_sdk_message_delete_message(void*, const char*, int64_t, void*, void*);
extern uint64_t im_sdk_message_edit_message(void*, const char*, const char*, int64_t, void*, void*);
extern uint64_t im_sdk_message_pull_messages(void*, const void*, uint32_t, int32_t, int64_t, void*, void*);
extern int im_sdk_message_decode_custom(const uint8_t*, uint32_t, char**, char**);
extern uint64_t im_sdk_conversation_refresh_conversations(void*, void*, void*, void*);
extern uint64_t im_sdk_conversation_delete_conversation(void*, const char*, int64_t, void*, void*);
extern uint64_t im_sdk_conversation_mark_conversation_read(void*, const char*, void*, void*);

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

uint64_t agent_pocket_refresh_conversations(void* client,
                                            ap_dart_conv_row_cb_t dart_row_cb,
                                            void* dart_done_cb) {
  return im_sdk_conversation_refresh_conversations(
      client, (void*)&ap_conv_row_trampoline, dart_done_cb, (void*)dart_row_cb);
}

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

int agent_pocket_watch_connection(void* client, ap_dart_conn_watch_cb_t dart_cb, void** out) {
  return im_sdk_client_watch_connection(client, (void*)&ap_conn_watch_trampoline, (void*)dart_cb, out);
}

void agent_pocket_free_conn_snapshot(ap_connection_snapshot_t* heap_snap) {
  free(heap_snap);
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
      (void*)&im_sdk_client_watch_connection,
      (void*)&im_sdk_client_ensure_connection,
      (void*)&im_sdk_client_set_system_network_available,
      (void*)&im_sdk_client_logged_in_user,
      (void*)&im_sdk_client_cancel,
      (void*)&im_sdk_client_cancel_request,
      (void*)&im_sdk_client_open_user_db,
      (void*)&im_sdk_client_close_user_db,
      (void*)&im_sdk_client_has_user_db,
      (void*)&im_sdk_user_create_user,
      (void*)&im_sdk_user_sign_in,
      (void*)&im_sdk_user_auth_token,
      (void*)&im_sdk_user_refresh_token,
      (void*)&im_sdk_user_logout,
      (void*)&im_sdk_user_update_settings,
      (void*)&im_sdk_message_listen_custom_messages,
      (void*)&im_sdk_message_send_custom,
      (void*)&im_sdk_message_cancel_send,
      (void*)&im_sdk_message_resend,
      (void*)&im_sdk_message_recall,
      (void*)&im_sdk_message_delete_message,
      (void*)&im_sdk_message_edit_message,
      (void*)&im_sdk_message_pull_messages,
      (void*)&im_sdk_message_decode_custom,
      (void*)&im_sdk_conversation_refresh_conversations,
      (void*)&im_sdk_conversation_delete_conversation,
      (void*)&im_sdk_conversation_mark_conversation_read,
      (void*)&agent_pocket_listen_custom_messages,
      (void*)&agent_pocket_free_custom_event,
      (void*)&agent_pocket_refresh_conversations,
      (void*)&agent_pocket_free_conv_state,
      (void*)&agent_pocket_watch_connection,
      (void*)&agent_pocket_free_conn_snapshot,
  };
  return (void*)syms;
}
