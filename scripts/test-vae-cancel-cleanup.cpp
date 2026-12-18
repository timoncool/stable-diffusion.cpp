// Standalone C++17: no GPU, model files or GGML required.
#include "../src/model/vae/vae_tile_scope.hpp"

#include <cstdlib>

struct Cancelled {};

int main() {
    for (int owned = 0; owned <= 1; ++owned) {
        for (int fail = 0; fail <= 3; ++fail) {
            int restored = 0;
            int ended    = 0;
            auto work    = [&] {
                // Initial progress, then progress after each of two merges.
                for (int step = 0; step <= 2; ++step) {
                    if (step == fail) {
                        throw Cancelled{};
                    }
                }
                return 42;
            };
            try {
                auto result = sd::run_vae_tiles(
                    work,
                    [&] { ++restored; },
                    [&] {
                        if (restored != 1) {
                            std::abort();
                        }
                        ++ended;
                    }, owned != 0);
                if (fail != 3 || result != 42 || restored != 1 || ended != 0) {
                    return 1;
                }
            } catch (const Cancelled&) {
                if (fail == 3 || restored != 1 || ended != owned) {
                    return 2;
                }
            }
        }
    }
}
