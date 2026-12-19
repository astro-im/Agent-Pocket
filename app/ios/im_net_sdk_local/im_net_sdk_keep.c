#include <stdint.h>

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
extern uint64_t im_sdk_user_create_user(void*, const char*, const char*, const char*, const char*, const char*, int64_t, void*, void*);
extern uint64_t im_sdk_user_sign_in(void*, const char*, const char*, int64_t, void*, void*);
extern uint64_t im_sdk_user_update_settings(void*, const void*, int64_t, void*, void*);
extern int im_sdk_message_listen_custom_messages(void*, void*, void*, void**);
extern uint64_t im_sdk_message_send_custom(void*, const char*, int32_t, const char*, const char*, const char*, const void*, uint32_t, int64_t, void*, void*);
extern uint64_t im_sdk_message_pull_messages(void*, const void*, uint32_t, int32_t, int64_t, void*, void*);
extern int im_sdk_message_decode_custom(const uint8_t*, uint32_t, char**, char**);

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
      (void*)&im_sdk_user_create_user,
      (void*)&im_sdk_user_sign_in,
      (void*)&im_sdk_user_update_settings,
      (void*)&im_sdk_message_listen_custom_messages,
      (void*)&im_sdk_message_send_custom,
      (void*)&im_sdk_message_pull_messages,
      (void*)&im_sdk_message_decode_custom,
  };
  return (void*)syms;
}
