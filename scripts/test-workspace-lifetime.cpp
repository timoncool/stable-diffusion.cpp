// Standalone C++17 regression: no GPU, GGML, model or test framework required.
#include "../src/core/workspace_lifetime.h"

#include <cstdlib>
#include <initializer_list>
#include <stdexcept>

static void check(bool ok) {
    if (!ok) {
        std::abort();
    }
}

int main() {
    for (int failure : {0, 1, 2}) {
        sd::WorkspaceSegment segment;
        int calls = 0;
        auto sync = [&] {
            if (++calls == failure) {
                throw std::runtime_error("mock queue submit");
            }
        };
        segment.begin();
        try {
            check(segment.synchronize(sync, false));
            check(segment.active());
            check(segment.synchronize(sync, true));
            check(failure == 0);
        } catch (const std::runtime_error&) {
            check(failure != 0);
        }
        check(!segment.active());
        // Both destructors must observe a failure, neither may submit again.
        check(segment.synchronize(sync, true) == (failure == 0));
        check(segment.synchronize(sync, true) == (failure == 0));
        check(calls == (failure == 1 ? 1 : 2));
        segment.reset();
        segment.begin();
        check(segment.synchronize(sync, true));
        check(calls == (failure == 1 ? 2 : 3));

        int* handle = &failure;
        int frees   = 0;
        auto release = [&](int* p) {
            ++frees;
            check(handle == nullptr && p == &failure);
            if (failure == 1) {
                throw std::runtime_error("mock free");
            }
            if (failure == 2) {
                throw 42;
            }
        };
        try {
            sd::retire_scheduler(handle, release);
            check(failure == 0);
        } catch (...) {
            check(failure != 0);
        }
        sd::retire_scheduler(handle, release);
        check(frees == 1);
    }
}
