#include <pthread.h>

// HotSpot can return from DestroyJavaVM in JIT write mode on Apple Silicon.
// Restore execute mode before returning to the CLR's JIT-compiled caller.
int destroy_vm(void *vm, int (*destroy)(void *)) {
    int result = destroy(vm);
    pthread_jit_write_protect_np(1);
    return result;
}
