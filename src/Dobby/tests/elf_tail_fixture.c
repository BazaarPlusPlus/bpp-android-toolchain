#define FIXTURE(name)                                                                                                  \
  __attribute__((visibility("default"), naked)) int name(int value) {                                                  \
    __asm__("add w0, w0, #7\nret");                                                                                    \
  }
FIXTURE(tail_fixture)
FIXTURE(tail_fixture1)
FIXTURE(tail_fixture2)
FIXTURE(tail_fixture3)
