#include <os/log.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <time.h>

// Keep required C ABI symbols from libim_net_sdk.a visible to Dart DynamicLibrary.process().
extern int im_sdk_client_version(char*, uint32_t);
extern int im_sdk_client_set_log_level(int32_t);
extern int im_sdk_client_set_log_callback(void*, void*);
extern int im_sdk_client_set_storage_directory(const char*, const char*);
extern int im_sdk_client_clear_nav_sources(void);
extern int im_sdk_client_add_nav_source(const char*, const char*, int);
extern int im_sdk_client_init(const char*, const char*);
extern void* im_sdk_client_create(void);
extern void im_sdk_client_shutdown(void*);
extern void im_sdk_client_destroy(void*);
extern void im_sdk_client_free_callback_buffer(const void*);
extern void im_sdk_client_unlisten(void*, void*);
extern uint64_t im_sdk_client_connect(void*, int64_t, void*, void*);
extern uint64_t im_sdk_client_disconnect(void*, void*, void*);
extern int im_sdk_client_watch_connection(void*, void*, void*, void**);
extern uint64_t im_sdk_client_ensure_connection(void*, int32_t, int64_t, void*, void*);
extern int im_sdk_client_set_system_network_available(void*, int32_t);
extern int im_sdk_client_logged_in_user(void*, char*, uint32_t);
extern void im_sdk_client_cancel(void*, uint64_t);
extern void im_sdk_client_cancel_request(void*, uint64_t);
extern uint64_t im_sdk_client_request(void*, const char*, const char*, const uint8_t*, uint32_t, int64_t, void*, void*);
extern uint64_t im_sdk_client_request_to(void*, const char*, const char*, const char*, const uint8_t*, uint32_t, int64_t, void*, void*);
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
extern uint64_t im_sdk_contact_add_contact(void*, const char*, int32_t, const char*, const char*, int64_t, void*, void*);
extern uint64_t im_sdk_contact_batch_check_online_status(void*, const char* const*, uint32_t, int64_t, void*, void*);
extern int im_sdk_contact_listen_presence(void*, void*, void*, void**);
extern uint64_t im_sdk_file_send_private(void*, const void*, int64_t, void*, void*);
extern int im_sdk_file_private_progress(void*, uint64_t, uint32_t*, uint64_t*, uint64_t*);
extern uint64_t im_sdk_file_abort_private(void*, const char*, const char*, const char*, int64_t, void*, void*);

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

typedef struct ap_contact_presence_t {
  uint32_t struct_size;
  const char* user_id;
  int is_online;
} ap_contact_presence_t;

typedef void (*ap_dart_custom_cb_t)(ap_custom_event_t* heap_ev, void* user_data);
typedef void (*ap_dart_conv_row_cb_t)(ap_conv_state_t* heap_row, void* user_data);
typedef void (*ap_dart_conn_watch_cb_t)(ap_connection_snapshot_t* heap_snap, void* user_data);
typedef void (*ap_dart_presence_cb_t)(ap_contact_presence_t* heap_ev, void* user_data);
typedef void (*ap_dart_op_cb_t)(uint64_t req_id, int32_t code, const char* msg,
                                const uint8_t* payload, uint32_t payload_len, void* user_data);
typedef void (*ap_dart_session_cb_t)(uint64_t op_id, int32_t code, const char* msg,
                                     const char* uid, const char* at, const char* rt,
                                     int64_t exp, int64_t rexp, void* user_data);
typedef void (*ap_dart_settings_cb_t)(uint64_t req_id, int32_t code, const char* msg,
                                      const void* settings, void* user_data);
typedef void (*ap_dart_ensure_conn_cb_t)(uint64_t op_id, int32_t outcome,
                                         const ap_connection_snapshot_t* snap,
                                         const void* err, void* user_data);

#define AP_MAX_CB_SLOTS 128
#define AP_MAX_CONV_SLOTS 16

typedef struct ap_cb_slot_t {
  uint32_t gen;
  uintptr_t token;
  void* dart_cb;
} ap_cb_slot_t;

typedef struct ap_conv_slot_t {
  uint32_t gen;
  uintptr_t token;
  ap_dart_conv_row_cb_t row_cb;
  ap_dart_op_cb_t done_cb;
} ap_conv_slot_t;

static pthread_mutex_t g_ap_mu = PTHREAD_MUTEX_INITIALIZER;
static uint32_t g_client_gen = 0;
static uint32_t g_slot_seq = 0;
static uint32_t g_slot_cursor = 0;
static uint32_t g_conv_cursor = 0;
static int g_callbacks_enabled = 0;
static void* g_active_client = NULL;
static void* g_custom_listen = NULL;
static void* g_conn_watch_listen = NULL;
static void* g_presence_listen = NULL;
static ap_dart_custom_cb_t g_dart_custom_cb = NULL;
static ap_dart_conn_watch_cb_t g_dart_conn_watch_cb = NULL;
static ap_dart_presence_cb_t g_dart_presence_cb = NULL;
static ap_cb_slot_t g_cb_slots[AP_MAX_CB_SLOTS];
static ap_conv_slot_t g_conv_slots[AP_MAX_CONV_SLOTS];

static uintptr_t ap_next_token_locked(uint32_t idx) {
  uint32_t seq = (++g_slot_seq) & 0x00FFFFFFu;
  if (seq == 0) seq = (++g_slot_seq) & 0x00FFFFFFu;
  return ((uintptr_t)seq << 8) | (uintptr_t)(idx + 1u);
}

static void* ap_take_cb_slot_locked(uintptr_t token) {
  uint32_t raw = (uint32_t)(token & 0xFFu);
  if (raw == 0 || raw > AP_MAX_CB_SLOTS) return NULL;
  ap_cb_slot_t* s = &g_cb_slots[raw - 1u];
  if (s->token != token) return NULL;
  void* cb = (g_callbacks_enabled && s->gen == g_client_gen) ? s->dart_cb : NULL;
  s->token = 0;
  s->dart_cb = NULL;
  return cb;
}

static void ap_free_custom_fields(const ap_custom_event_t* ev) {
  if (ev->message_id) im_sdk_client_free_callback_buffer(ev->message_id);
  if (ev->conversation_id) im_sdk_client_free_callback_buffer(ev->conversation_id);
  if (ev->client_nonce) im_sdk_client_free_callback_buffer(ev->client_nonce);
  if (ev->sender_user_id) im_sdk_client_free_callback_buffer(ev->sender_user_id);
  if (ev->target_id) im_sdk_client_free_callback_buffer(ev->target_id);
  if (ev->custom_data) im_sdk_client_free_callback_buffer(ev->custom_data);
  if (ev->ext) im_sdk_client_free_callback_buffer(ev->ext);
}

void agent_pocket_release_client(void* target_client) {
  void* old_client = NULL;
  void* old_custom = NULL;
  void* old_watch = NULL;
  void* old_presence = NULL;

  pthread_mutex_lock(&g_ap_mu);
  if (!g_active_client || (target_client && target_client != g_active_client)) {
    pthread_mutex_unlock(&g_ap_mu);
    return;
  }
  g_callbacks_enabled = 0;
  g_client_gen++;
  g_dart_custom_cb = NULL;
  g_dart_conn_watch_cb = NULL;
  g_dart_presence_cb = NULL;
  for (int i = 0; i < AP_MAX_CB_SLOTS; ++i) {
    g_cb_slots[i].token = 0;
    g_cb_slots[i].dart_cb = NULL;
  }
  for (int i = 0; i < AP_MAX_CONV_SLOTS; ++i) {
    g_conv_slots[i].token = 0;
    g_conv_slots[i].row_cb = NULL;
    g_conv_slots[i].done_cb = NULL;
  }
  old_client = g_active_client;
  old_custom = g_custom_listen;
  old_watch = g_conn_watch_listen;
  old_presence = g_presence_listen;
  g_active_client = NULL;
  g_custom_listen = NULL;
  g_conn_watch_listen = NULL;
  g_presence_listen = NULL;
  pthread_mutex_unlock(&g_ap_mu);

  if (old_presence) im_sdk_client_unlisten(old_client, old_presence);
  if (old_watch) im_sdk_client_unlisten(old_client, old_watch);
  if (old_custom) im_sdk_client_unlisten(old_client, old_custom);
  im_sdk_client_shutdown(old_client);
  im_sdk_client_destroy(old_client);
}

void* agent_pocket_create_client(void) {
  agent_pocket_release_client(NULL);
  void* client = im_sdk_client_create();
  if (!client) return NULL;
  pthread_mutex_lock(&g_ap_mu);
  g_client_gen++;
  if (g_client_gen == 0) g_client_gen = 1;
  g_active_client = client;
  g_callbacks_enabled = 1;
  pthread_mutex_unlock(&g_ap_mu);
  return client;
}

void agent_pocket_cancel_id(void* client, uint64_t id) {
  if (!client || id == 0) return;
  pthread_mutex_lock(&g_ap_mu);
  int alive = (g_callbacks_enabled && client == g_active_client);
  pthread_mutex_unlock(&g_ap_mu);
  if (!alive) return;
  im_sdk_client_cancel(client, id);
  im_sdk_client_cancel_request(client, id);
}

void* agent_pocket_alloc_cb_slot(void* dart_cb) {
  if (!dart_cb) return NULL;
  uintptr_t token = 0;
  pthread_mutex_lock(&g_ap_mu);
  uint32_t chosen = g_slot_cursor % AP_MAX_CB_SLOTS;
  for (uint32_t n = 0; n < AP_MAX_CB_SLOTS; ++n) {
    uint32_t idx = (g_slot_cursor + n) % AP_MAX_CB_SLOTS;
    if (g_cb_slots[idx].token == 0 || g_cb_slots[idx].gen != g_client_gen) {
      chosen = idx;
      break;
    }
  }
  g_slot_cursor = (chosen + 1u) % AP_MAX_CB_SLOTS;
  token = ap_next_token_locked(chosen);
  g_cb_slots[chosen].gen = g_client_gen;
  g_cb_slots[chosen].token = token;
  g_cb_slots[chosen].dart_cb = g_callbacks_enabled ? dart_cb : NULL;
  pthread_mutex_unlock(&g_ap_mu);
  return (void*)token;
}

void agent_pocket_free_cb_slot(void* slot_token) {
  uintptr_t token = (uintptr_t)slot_token;
  if (!token) return;
  pthread_mutex_lock(&g_ap_mu);
  (void)ap_take_cb_slot_locked(token);
  pthread_mutex_unlock(&g_ap_mu);
}

void agent_pocket_op_trampoline(uint64_t req_id, int32_t code, const char* msg,
                                const uint8_t* payload, uint32_t len, void* user_data) {
  int delivered = 0;
  pthread_mutex_lock(&g_ap_mu);
  ap_dart_op_cb_t cb = (ap_dart_op_cb_t)ap_take_cb_slot_locked((uintptr_t)user_data);
  if (cb) {
    cb(req_id, code, msg, payload, len, NULL);
    delivered = 1;
  }
  pthread_mutex_unlock(&g_ap_mu);
  if (!delivered) {
    if (msg) im_sdk_client_free_callback_buffer(msg);
    if (payload) im_sdk_client_free_callback_buffer(payload);
  }
}

void agent_pocket_session_trampoline(uint64_t op_id, int32_t code, const char* msg,
                                     const char* uid, const char* at, const char* rt,
                                     int64_t exp, int64_t rexp, void* user_data) {
  int delivered = 0;
  pthread_mutex_lock(&g_ap_mu);
  ap_dart_session_cb_t cb = (ap_dart_session_cb_t)ap_take_cb_slot_locked((uintptr_t)user_data);
  if (cb) {
    cb(op_id, code, msg, uid, at, rt, exp, rexp, NULL);
    delivered = 1;
  }
  pthread_mutex_unlock(&g_ap_mu);
  if (!delivered) {
    if (msg) im_sdk_client_free_callback_buffer(msg);
    if (uid) im_sdk_client_free_callback_buffer(uid);
    if (at) im_sdk_client_free_callback_buffer(at);
    if (rt) im_sdk_client_free_callback_buffer(rt);
  }
}

void agent_pocket_settings_trampoline(uint64_t req_id, int32_t code, const char* msg,
                                      const void* settings, void* user_data) {
  int delivered = 0;
  pthread_mutex_lock(&g_ap_mu);
  ap_dart_settings_cb_t cb = (ap_dart_settings_cb_t)ap_take_cb_slot_locked((uintptr_t)user_data);
  if (cb) {
    cb(req_id, code, msg, NULL, NULL);
    delivered = 1;
  }
  pthread_mutex_unlock(&g_ap_mu);
  (void)settings;
  if (!delivered && msg) {
    im_sdk_client_free_callback_buffer(msg);
  }
}

void agent_pocket_ensure_conn_trampoline(uint64_t op_id, int32_t outcome,
                                         const ap_connection_snapshot_t* snap,
                                         const void* err, void* user_data) {
  int delivered = 0;
  pthread_mutex_lock(&g_ap_mu);
  ap_dart_ensure_conn_cb_t cb =
      (ap_dart_ensure_conn_cb_t)ap_take_cb_slot_locked((uintptr_t)user_data);
  if (cb) {
    cb(op_id, outcome, snap, err, NULL);
    delivered = 1;
  }
  pthread_mutex_unlock(&g_ap_mu);
  if (!delivered) {
    if (snap) im_sdk_client_free_callback_buffer(snap);
    if (err) im_sdk_client_free_callback_buffer(err);
  }
}

static void ap_custom_trampoline(const ap_custom_event_t* stack_ev, void* user_data) {
  if (!stack_ev) return;
  uint32_t ev_gen = (uint32_t)(uintptr_t)user_data;
  int delivered = 0;
  pthread_mutex_lock(&g_ap_mu);
  if (g_callbacks_enabled && ev_gen == g_client_gen && g_dart_custom_cb) {
    ap_custom_event_t* heap_ev = (ap_custom_event_t*)malloc(sizeof(ap_custom_event_t));
    if (heap_ev) {
      memcpy(heap_ev, stack_ev, sizeof(ap_custom_event_t));
      g_dart_custom_cb(heap_ev, NULL);
      delivered = 1;
    }
  }
  pthread_mutex_unlock(&g_ap_mu);
  if (!delivered) {
    ap_free_custom_fields(stack_ev);
  }
}

int agent_pocket_listen_custom_messages(void* client, ap_dart_custom_cb_t dart_cb, void** out) {
  pthread_mutex_lock(&g_ap_mu);
  uint32_t gen = g_client_gen;
  g_dart_custom_cb = dart_cb;
  pthread_mutex_unlock(&g_ap_mu);

  void* handle = NULL;
  int rc = im_sdk_message_listen_custom_messages(
      client, (void*)&ap_custom_trampoline, (void*)(uintptr_t)gen, &handle);
  if (rc == 0) {
    pthread_mutex_lock(&g_ap_mu);
    if (gen == g_client_gen) g_custom_listen = handle;
    pthread_mutex_unlock(&g_ap_mu);
    if (out) *out = handle;
  }
  return rc;
}

void agent_pocket_free_custom_event(ap_custom_event_t* heap_ev) {
  free(heap_ev);
}

typedef struct ap_conv_pull_spec_t {
  int32_t conv_type;
  const char* target_id;
  const char* conversation_id;
  int64_t last_conv_seq;
} ap_conv_pull_spec_t;

typedef struct ap_chat_message_event_t {
  uint32_t struct_size;
  const char* message_id;
  const char* conversation_id;
  const char* client_nonce;
  const char* sender_user_id;
  const char* target_id;
  int direction;
  const char* message_type;
  const uint8_t* content;
  uint32_t content_len;
  int64_t server_seq;
  int64_t created_at_ms;
  int status;
  int unread;
  int64_t last_read_seq;
} ap_chat_message_event_t;

typedef struct ap_conv_pull_state_t {
  uint32_t struct_size;
  int32_t conv_type;
  const char* target_id;
  const char* conversation_id;
  int64_t max_conv_seq;
  int has_more;
} ap_conv_pull_state_t;

static void ap_pull_custom_cb(uint64_t req_id,
                              int code,
                              const char* message,
                              const ap_chat_message_event_t* messages,
                              uint32_t message_count,
                              const ap_conv_pull_state_t* states,
                              uint32_t state_count,
                              void* user_data) {
  (void)req_id;
  uint32_t ev_gen = (uint32_t)(uintptr_t)user_data;
  if (messages) {
    for (uint32_t i = 0; i < message_count; ++i) {
      const ap_chat_message_event_t* m = &messages[i];
      int transferred = 0;
      if (code == 0 && m->content && m->content_len > 0) {
        char* custom_data = NULL;
        char* ext = NULL;
        if (im_sdk_message_decode_custom(m->content, m->content_len, &custom_data, &ext) == 0) {
          pthread_mutex_lock(&g_ap_mu);
          if (g_callbacks_enabled && ev_gen == g_client_gen && g_dart_custom_cb) {
            ap_custom_event_t* heap_ev = (ap_custom_event_t*)calloc(1, sizeof(ap_custom_event_t));
            if (heap_ev) {
              heap_ev->struct_size = (uint32_t)sizeof(ap_custom_event_t);
              heap_ev->message_id = m->message_id;
              heap_ev->conversation_id = m->conversation_id;
              heap_ev->client_nonce = m->client_nonce;
              heap_ev->sender_user_id = m->sender_user_id;
              heap_ev->target_id = m->target_id;
              heap_ev->direction = m->direction;
              heap_ev->conversation_type = 1;
              heap_ev->custom_data = custom_data;
              heap_ev->ext = ext;
              heap_ev->server_seq = m->server_seq;
              heap_ev->created_at_ms = m->created_at_ms;
              heap_ev->is_persistent = 1;
              g_dart_custom_cb(heap_ev, NULL);
              transferred = 1;
            }
          }
          pthread_mutex_unlock(&g_ap_mu);
          if (!transferred) {
            if (custom_data) im_sdk_client_free_callback_buffer(custom_data);
            if (ext) im_sdk_client_free_callback_buffer(ext);
          }
        }
      }
      if (!transferred) {
        if (m->message_id) im_sdk_client_free_callback_buffer(m->message_id);
        if (m->conversation_id) im_sdk_client_free_callback_buffer(m->conversation_id);
        if (m->client_nonce) im_sdk_client_free_callback_buffer(m->client_nonce);
        if (m->sender_user_id) im_sdk_client_free_callback_buffer(m->sender_user_id);
        if (m->target_id) im_sdk_client_free_callback_buffer(m->target_id);
      }
      if (m->message_type) im_sdk_client_free_callback_buffer(m->message_type);
      if (m->content) im_sdk_client_free_callback_buffer(m->content);
    }
    im_sdk_client_free_callback_buffer(messages);
  }
  if (states) {
    for (uint32_t i = 0; i < state_count; ++i) {
      if (states[i].target_id) im_sdk_client_free_callback_buffer(states[i].target_id);
      if (states[i].conversation_id) im_sdk_client_free_callback_buffer(states[i].conversation_id);
    }
    im_sdk_client_free_callback_buffer(states);
  }
  if (message) im_sdk_client_free_callback_buffer(message);
}

uint64_t agent_pocket_pull_custom_messages(void* client,
                                           const char* peer_uid,
                                           const char* conversation_id,
                                           int64_t last_conv_seq,
                                           int32_t limit,
                                           int64_t timeout_ms) {
  if (!client || !peer_uid || !peer_uid[0]) return 0;
  pthread_mutex_lock(&g_ap_mu);
  uint32_t gen = g_client_gen;
  int alive = (g_callbacks_enabled && client == g_active_client);
  pthread_mutex_unlock(&g_ap_mu);
  if (!alive) return 0;
  ap_conv_pull_spec_t spec;
  spec.conv_type = 1;
  spec.target_id = peer_uid;
  spec.conversation_id = conversation_id ? conversation_id : "";
  spec.last_conv_seq = last_conv_seq > 0 ? last_conv_seq : 0;
  return im_sdk_message_pull_messages(
      client, &spec, 1, limit > 0 ? limit : 50, timeout_ms > 0 ? timeout_ms : 10000,
      (void*)&ap_pull_custom_cb, (void*)(uintptr_t)gen);
}

static void ap_conv_row_trampoline(const ap_conv_state_t* stack_row, void* user_data) {
  if (!stack_row) return;
  uintptr_t token = (uintptr_t)user_data;
  uint32_t raw = (uint32_t)(token & 0xFFu);
  int delivered = 0;
  pthread_mutex_lock(&g_ap_mu);
  if (raw > 0 && raw <= AP_MAX_CONV_SLOTS) {
    ap_conv_slot_t* s = &g_conv_slots[raw - 1u];
    if (g_callbacks_enabled && s->token == token && s->gen == g_client_gen && s->row_cb) {
      ap_conv_state_t* heap_row = (ap_conv_state_t*)malloc(sizeof(ap_conv_state_t));
      if (heap_row) {
        memcpy(heap_row, stack_row, sizeof(ap_conv_state_t));
        s->row_cb(heap_row, NULL);
        delivered = 1;
      }
    }
  }
  pthread_mutex_unlock(&g_ap_mu);
  if (!delivered) {
    if (stack_row->conversation_id) im_sdk_client_free_callback_buffer(stack_row->conversation_id);
    if (stack_row->target_id) im_sdk_client_free_callback_buffer(stack_row->target_id);
  }
}

static void ap_conv_done_trampoline(uint64_t req_id, int32_t code, const char* msg,
                                    const uint8_t* payload, uint32_t len, void* user_data) {
  uintptr_t token = (uintptr_t)user_data;
  uint32_t raw = (uint32_t)(token & 0xFFu);
  int delivered = 0;
  pthread_mutex_lock(&g_ap_mu);
  if (raw > 0 && raw <= AP_MAX_CONV_SLOTS) {
    ap_conv_slot_t* s = &g_conv_slots[raw - 1u];
    if (s->token == token) {
      ap_dart_op_cb_t done_cb =
          (g_callbacks_enabled && s->gen == g_client_gen) ? s->done_cb : NULL;
      s->token = 0;
      s->row_cb = NULL;
      s->done_cb = NULL;
      if (done_cb) {
        done_cb(req_id, code, msg, payload, len, NULL);
        delivered = 1;
      }
    }
  }
  pthread_mutex_unlock(&g_ap_mu);
  if (!delivered) {
    if (msg) im_sdk_client_free_callback_buffer(msg);
    if (payload) im_sdk_client_free_callback_buffer(payload);
  }
}

uint64_t agent_pocket_refresh_conversations(void* client,
                                            ap_dart_conv_row_cb_t dart_row_cb,
                                            ap_dart_op_cb_t dart_done_cb,
                                            void** out_token) {
  uintptr_t token = 0;
  pthread_mutex_lock(&g_ap_mu);
  uint32_t chosen = g_conv_cursor % AP_MAX_CONV_SLOTS;
  for (uint32_t n = 0; n < AP_MAX_CONV_SLOTS; ++n) {
    uint32_t idx = (g_conv_cursor + n) % AP_MAX_CONV_SLOTS;
    if (g_conv_slots[idx].token == 0 || g_conv_slots[idx].gen != g_client_gen) {
      chosen = idx;
      break;
    }
  }
  g_conv_cursor = (chosen + 1u) % AP_MAX_CONV_SLOTS;
  token = ap_next_token_locked(chosen);
  g_conv_slots[chosen].gen = g_client_gen;
  g_conv_slots[chosen].token = token;
  g_conv_slots[chosen].row_cb = g_callbacks_enabled ? dart_row_cb : NULL;
  g_conv_slots[chosen].done_cb = g_callbacks_enabled ? dart_done_cb : NULL;
  pthread_mutex_unlock(&g_ap_mu);

  if (out_token) *out_token = (void*)token;
  uint64_t op_id = im_sdk_conversation_refresh_conversations(
      client, (void*)&ap_conv_row_trampoline, (void*)&ap_conv_done_trampoline, (void*)token);
  if (op_id == 0) {
    pthread_mutex_lock(&g_ap_mu);
    if (g_conv_slots[chosen].token == token) {
      g_conv_slots[chosen].token = 0;
      g_conv_slots[chosen].row_cb = NULL;
      g_conv_slots[chosen].done_cb = NULL;
    }
    pthread_mutex_unlock(&g_ap_mu);
  }
  return op_id;
}

void agent_pocket_free_conv_slot(void* slot_token) {
  uintptr_t token = (uintptr_t)slot_token;
  uint32_t raw = (uint32_t)(token & 0xFFu);
  if (raw == 0 || raw > AP_MAX_CONV_SLOTS) return;
  pthread_mutex_lock(&g_ap_mu);
  ap_conv_slot_t* s = &g_conv_slots[raw - 1u];
  if (s->token == token) {
    s->token = 0;
    s->row_cb = NULL;
    s->done_cb = NULL;
  }
  pthread_mutex_unlock(&g_ap_mu);
}

void agent_pocket_free_conv_state(ap_conv_state_t* heap_row) {
  free(heap_row);
}

static void ap_conn_watch_trampoline(const ap_connection_snapshot_t* stack_snap, void* user_data) {
  if (!stack_snap) return;
  uint32_t snap_gen = (uint32_t)(uintptr_t)user_data;
  pthread_mutex_lock(&g_ap_mu);
  if (g_callbacks_enabled && snap_gen == g_client_gen && g_dart_conn_watch_cb) {
    ap_connection_snapshot_t* heap_snap =
        (ap_connection_snapshot_t*)malloc(sizeof(ap_connection_snapshot_t));
    if (heap_snap) {
      memcpy(heap_snap, stack_snap, sizeof(ap_connection_snapshot_t));
      g_dart_conn_watch_cb(heap_snap, NULL);
    }
  }
  pthread_mutex_unlock(&g_ap_mu);
}

int agent_pocket_watch_connection(void* client, ap_dart_conn_watch_cb_t dart_cb, void** out) {
  pthread_mutex_lock(&g_ap_mu);
  uint32_t gen = g_client_gen;
  g_dart_conn_watch_cb = dart_cb;
  pthread_mutex_unlock(&g_ap_mu);

  void* handle = NULL;
  int rc = im_sdk_client_watch_connection(
      client, (void*)&ap_conn_watch_trampoline, (void*)(uintptr_t)gen, &handle);
  if (rc == 0) {
    pthread_mutex_lock(&g_ap_mu);
    if (gen == g_client_gen) g_conn_watch_listen = handle;
    pthread_mutex_unlock(&g_ap_mu);
    if (out) *out = handle;
  }
  return rc;
}

void agent_pocket_free_conn_snapshot(ap_connection_snapshot_t* heap_snap) {
  free(heap_snap);
}

static void ap_presence_trampoline(const ap_contact_presence_t* stack_ev, void* user_data) {
  if (!stack_ev) return;
  uint32_t ev_gen = (uint32_t)(uintptr_t)user_data;
  pthread_mutex_lock(&g_ap_mu);
  int delivered = 0;
  if (g_callbacks_enabled && ev_gen == g_client_gen && g_dart_presence_cb) {
    ap_contact_presence_t* heap_ev = (ap_contact_presence_t*)malloc(sizeof(ap_contact_presence_t));
    if (heap_ev) {
      memcpy(heap_ev, stack_ev, sizeof(ap_contact_presence_t));
      g_dart_presence_cb(heap_ev, NULL);
      delivered = 1;
    }
  }
  pthread_mutex_unlock(&g_ap_mu);
  if (!delivered && stack_ev->user_id) {
    im_sdk_client_free_callback_buffer(stack_ev->user_id);
  }
}

int agent_pocket_listen_presence(void* client, ap_dart_presence_cb_t dart_cb, void** out) {
  pthread_mutex_lock(&g_ap_mu);
  uint32_t gen = g_client_gen;
  g_dart_presence_cb = dart_cb;
  pthread_mutex_unlock(&g_ap_mu);

  void* handle = NULL;
  int rc = im_sdk_contact_listen_presence(
      client, (void*)&ap_presence_trampoline, (void*)(uintptr_t)gen, &handle);
  if (rc == 0) {
    pthread_mutex_lock(&g_ap_mu);
    if (gen == g_client_gen) g_presence_listen = handle;
    pthread_mutex_unlock(&g_ap_mu);
    if (out) *out = handle;
  }
  return rc;
}

void agent_pocket_free_presence_event(ap_contact_presence_t* heap_ev) {
  free(heap_ev);
}

static pthread_mutex_t g_sdk_log_mu = PTHREAD_MUTEX_INITIALIZER;
static FILE* g_sdk_log_fp = NULL;
static char g_sdk_log_path[1024] = {0};
static long g_sdk_log_max_bytes = 512 * 1024;

static int ap_is_sensitive_log_line(const char* message) {
  if (!message) return 1;
  return strstr(message, "access_token") != NULL ||
         strstr(message, "refresh_token") != NULL ||
         strstr(message, "client_secret") != NULL ||
         strstr(message, "password") != NULL ||
         strstr(message, "eyJ") != NULL;
}

static int ap_should_persist_sdk_log(int32_t level, const char* message) {
  if (!message || !message[0] || ap_is_sensitive_log_line(message)) return 0;
  if (level >= 2) return 1;  // WARN / ERROR always persisted
  return strstr(message, "[nav]") != NULL ||
         strstr(message, "[ensure]") != NULL ||
         strstr(message, "[KEEPALIVE]") != NULL ||
         strstr(message, "stale wall clock") != NULL ||
         strstr(message, "handshake") != NULL ||
         strstr(message, "Connection Status") != NULL;
}

static void ap_write_relay_log_locked(const char* prefix, const char* message) {
  if (g_sdk_log_path[0] == '\0' || !message || !message[0]) return;
  if (!g_sdk_log_fp) {
    g_sdk_log_fp = fopen(g_sdk_log_path, "ab");
  }
  if (!g_sdk_log_fp) return;
  long pos = ftell(g_sdk_log_fp);
  if (pos > g_sdk_log_max_bytes) {
    fclose(g_sdk_log_fp);
    g_sdk_log_fp = NULL;
    char backup[1040];
    snprintf(backup, sizeof(backup), "%s.1", g_sdk_log_path);
    remove(backup);
    rename(g_sdk_log_path, backup);
    g_sdk_log_fp = fopen(g_sdk_log_path, "ab");
  }
  if (!g_sdk_log_fp) return;
  if (prefix && prefix[0]) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    struct tm tm_buf;
    localtime_r(&tv.tv_sec, &tm_buf);
    fprintf(
        g_sdk_log_fp,
        "%04d-%02d-%02d %02d:%02d:%02d.%03d %s %s\n",
        tm_buf.tm_year + 1900,
        tm_buf.tm_mon + 1,
        tm_buf.tm_mday,
        tm_buf.tm_hour,
        tm_buf.tm_min,
        tm_buf.tm_sec,
        (int)(tv.tv_usec / 1000),
        prefix,
        message);
  } else {
    fprintf(g_sdk_log_fp, "%s\n", message);
  }
  fflush(g_sdk_log_fp);
}

static void ap_sdk_file_log_sink(int32_t level, const char* message, void* user_data) {
  (void)user_data;
  if (!message || !message[0]) return;
  os_log_with_type(
      OS_LOG_DEFAULT,
      level >= 2 ? OS_LOG_TYPE_DEFAULT : OS_LOG_TYPE_INFO,
      "%{public}s",
      message);
  if (!ap_should_persist_sdk_log(level, message)) return;
  char tag[16];
  snprintf(tag, sizeof(tag), "[sdk:L%d]", (int)level);
  pthread_mutex_lock(&g_sdk_log_mu);
  ap_write_relay_log_locked(tag, message);
  pthread_mutex_unlock(&g_sdk_log_mu);
}

void agent_pocket_append_relay_log(const char* line) {
  if (!line || !line[0] || ap_is_sensitive_log_line(line)) return;
  pthread_mutex_lock(&g_sdk_log_mu);
  ap_write_relay_log_locked(NULL, line);
  pthread_mutex_unlock(&g_sdk_log_mu);
}

int agent_pocket_install_sdk_file_log(const char* log_path, int32_t max_bytes) {
  pthread_mutex_lock(&g_sdk_log_mu);
  if (g_sdk_log_fp) {
    fclose(g_sdk_log_fp);
    g_sdk_log_fp = NULL;
  }
  if (log_path && log_path[0]) {
    snprintf(g_sdk_log_path, sizeof(g_sdk_log_path), "%s", log_path);
    g_sdk_log_max_bytes = max_bytes > 65536 ? (long)max_bytes : (512 * 1024);
  } else {
    g_sdk_log_path[0] = '\0';
  }
  pthread_mutex_unlock(&g_sdk_log_mu);
  if (!log_path || !log_path[0]) {
    return im_sdk_client_set_log_callback(NULL, NULL);
  }
  return im_sdk_client_set_log_callback((void*)&ap_sdk_file_log_sink, NULL);
}

__attribute__((used)) void* agent_pocket_keep_im_sdk_symbols(void) {
  static void* const syms[] = {
      (void*)&im_sdk_client_version,
      (void*)&im_sdk_client_set_log_level,
      (void*)&im_sdk_client_set_log_callback,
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
      (void*)&im_sdk_client_request,
      (void*)&im_sdk_client_request_to,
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
      (void*)&im_sdk_contact_add_contact,
      (void*)&im_sdk_contact_batch_check_online_status,
      (void*)&im_sdk_contact_listen_presence,
      (void*)&im_sdk_file_send_private,
      (void*)&im_sdk_file_private_progress,
      (void*)&im_sdk_file_abort_private,
      (void*)&agent_pocket_create_client,
      (void*)&agent_pocket_release_client,
      (void*)&agent_pocket_cancel_id,
      (void*)&agent_pocket_alloc_cb_slot,
      (void*)&agent_pocket_free_cb_slot,
      (void*)&agent_pocket_op_trampoline,
      (void*)&agent_pocket_session_trampoline,
      (void*)&agent_pocket_settings_trampoline,
      (void*)&agent_pocket_ensure_conn_trampoline,
      (void*)&agent_pocket_listen_custom_messages,
      (void*)&agent_pocket_free_custom_event,
      (void*)&agent_pocket_pull_custom_messages,
      (void*)&agent_pocket_refresh_conversations,
      (void*)&agent_pocket_free_conv_slot,
      (void*)&agent_pocket_free_conv_state,
      (void*)&agent_pocket_watch_connection,
      (void*)&agent_pocket_free_conn_snapshot,
      (void*)&agent_pocket_listen_presence,
      (void*)&agent_pocket_free_presence_event,
      (void*)&agent_pocket_install_sdk_file_log,
      (void*)&agent_pocket_append_relay_log,
  };
  return (void*)syms;
}
