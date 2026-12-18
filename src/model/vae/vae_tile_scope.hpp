#ifndef SD_MODEL_VAE_TILE_SCOPE_HPP
#define SD_MODEL_VAE_TILE_SCOPE_HPP

namespace sd {
    // DGL progress can throw cancellation before the first tile or after
    // any merge. Restore the axes before releasing the owned runner.
    template <typename Work, typename Restore, typename End>
    auto run_vae_tiles(Work work, Restore restore, End end, bool auto_end) {
        try {
            auto result = work();
            restore();
            return result;
        } catch (...) {
            restore();
            if (auto_end) {
                end();
            }
            throw;
        }
    }
}

#endif  // SD_MODEL_VAE_TILE_SCOPE_HPP
