/*
 * Stands in for libpipewire-0.3 when mpv is linked, and opens the real one when mpv first wants to play through it.
 * Linked the usual way, libmpv would not even load on a computer without PipeWire. Here mpv finds that PipeWire is
 * not available and goes on with PulseAudio or ALSA.
 *
 * Each function jumps to the address in its slot. Without PipeWire, that is one that returns 0, which mpv takes for a
 * failure in pw_thread_loop_new. mpv calls pw_init or pw_properties_new first, so these two open the library. A function that mpv newly uses and that is missing in this list
 * stops the build.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <pthread.h>
#include <stdint.h>
#include <time.h>

#define FUNCTIONS(X) \
    X(pw_context_connect) X(pw_context_destroy) X(pw_context_new) X(pw_core_get_context) X(pw_deinit) \
    X(pw_get_library_version) X(pw_properties_free) X(pw_properties_set) X(pw_properties_setf) \
    X(pw_proxy_destroy) X(pw_stream_add_listener) X(pw_stream_connect) X(pw_stream_dequeue_buffer) \
    X(pw_stream_destroy) X(pw_stream_flush) X(pw_stream_get_nsec) X(pw_stream_get_time_n) X(pw_stream_new) \
    X(pw_stream_queue_buffer) X(pw_stream_set_active) X(pw_stream_set_control) X(pw_stream_state_as_string) \
    X(pw_stream_update_params) X(pw_stream_update_properties) X(pw_thread_loop_destroy) X(pw_thread_loop_get_loop) \
    X(pw_thread_loop_get_time) X(pw_thread_loop_lock) X(pw_thread_loop_new) X(pw_thread_loop_signal) \
    X(pw_thread_loop_start) X(pw_thread_loop_stop) X(pw_thread_loop_timed_wait_full) X(pw_thread_loop_unlock) \
    X(pw_thread_loop_wait)

static intptr_t absent(void) { return 0; }

#define SLOT(name) __attribute__((visibility("hidden"))) void *slot_##name = (void *)absent;
FUNCTIONS(SLOT)
SLOT(pw_properties_new)

/* A jump leaves all arguments in place, also those of functions with a variable number of them. */
#define JUMP(name) \
    __asm__(".text\n.globl " #name "\n.hidden " #name "\n.type " #name ", @function\n" \
            #name ":\n  endbr64\n  jmp *slot_" #name "(%rip)\n.size " #name ", .-" #name "\n");
FUNCTIONS(JUMP)

/* The registers that carry arguments are kept; with the return address they leave the stack aligned for the call. */
__asm__(".text\n.globl pw_properties_new\n.hidden pw_properties_new\n.type pw_properties_new, @function\n"
        "pw_properties_new:\n  endbr64\n"
        "  push %rax\n  push %rdi\n  push %rsi\n  push %rdx\n  push %rcx\n  push %r8\n  push %r9\n"
        "  call pipewire_open\n"
        "  pop %r9\n  pop %r8\n  pop %rcx\n  pop %rdx\n  pop %rsi\n  pop %rdi\n  pop %rax\n"
        "  jmp *slot_pw_properties_new(%rip)\n.size pw_properties_new, .-pw_properties_new\n");

static void (*real_init)(int *argc, char ***argv);

/* PipeWire has this function since 1.0.4. mpv does the same for older versions, but only when it is built with one. */
static uint64_t now(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * UINT64_C(1000000000) + ts.tv_nsec;
}

static void load(void)
{
    void *lib = dlopen("libpipewire-0.3.so.0", RTLD_NOW | RTLD_LOCAL);
    if (!lib)
        return;
#define FIND(name) void *found_##name = dlsym(lib, #name);
    FUNCTIONS(FIND)
    FIND(pw_properties_new)
    if (!found_pw_stream_get_nsec)
        found_pw_stream_get_nsec = (void *)now;
    void *init = dlsym(lib, "pw_init");
#define CHECK(name) && found_##name
    if (!(init CHECK(pw_properties_new) FUNCTIONS(CHECK))) {
        dlclose(lib);
        return;
    }
#define FILL(name) slot_##name = found_##name;
    FUNCTIONS(FILL)
    FILL(pw_properties_new)
    real_init = (void (*)(int *, char ***))init;
}

__attribute__((visibility("hidden"))) void pipewire_open(void)
{
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    pthread_once(&once, load);
}

__attribute__((visibility("hidden"))) void pw_init(int *argc, char ***argv)
{
    pipewire_open();
    if (real_init)
        real_init(argc, argv);
}
