#ifndef SD_CORE_WORKSPACE_LIFETIME_H
#define SD_CORE_WORKSPACE_LIFETIME_H

#include <utility>

namespace sd {
    // This guard must outlive the execution and its cache/teardown work, but
    // unwind before GGMLRunner's GraphEndGuard calls discard_graph.
    class ExecutionGuard {
        bool& executing_;

    public:
        explicit ExecutionGuard(bool& executing)
            : executing_(executing) { executing_ = true; }
        ExecutionGuard(const ExecutionGuard&)            = delete;
        ExecutionGuard& operator=(const ExecutionGuard&) = delete;
        ~ExecutionGuard() noexcept { executing_ = false; }
    };

    // A Vulkan sync can submit pending work. A throwing submit must not be
    // replayed by the segment guard or by the outer graph cleanup.
    class WorkspaceSegment {
        enum class State { Idle, Active, Failed };
        State state_ = State::Idle;

    public:
        bool active() const { return state_ == State::Active; }
        void begin() { state_ = State::Active; }
        void reset() { state_ = State::Idle; }

        template <typename Sync>
        bool synchronize(Sync sync, bool finish) {
            if (!active()) {
                return state_ == State::Idle;
            }
            state_ = State::Failed;
            sync();
            state_ = finish ? State::Idle : State::Active;
            return true;
        }
    };

    template <typename Handle, typename Free>
    void retire_scheduler(Handle& scheduler, Free free_handle) {
        if (auto retiring = std::exchange(scheduler, nullptr)) {
            free_handle(retiring);
        }
    }
}

#endif  // SD_CORE_WORKSPACE_LIFETIME_H
