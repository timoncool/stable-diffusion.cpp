// Exercise the same nested unwind order as GGMLRunner and ExecutionEngine.
#include "../src/core/workspace_lifetime.h"

#include <cstdlib>
#include <stdexcept>

struct GraphEnd {
    bool& executing;
    int& discards;

    ~GraphEnd() {
        if (executing) {
            std::abort();
        }
        ++discards;
    }
};

int main() {
    bool executing = false;
    int discards   = 0;
    try {
        GraphEnd graph{executing, discards};
        sd::ExecutionGuard execution(executing);
        if (!executing) {
            return 1;
        }
        throw std::runtime_error("mock cache commit or scheduler teardown");
    } catch (const std::runtime_error&) {
        if (executing || discards != 1) {
            return 2;
        }
    }
    // A subsequent graph starts from an idle session.
    {
        sd::ExecutionGuard execution(executing);
        if (!executing) {
            return 3;
        }
    }
    return executing ? 4 : 0;
}
