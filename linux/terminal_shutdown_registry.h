#ifndef ERI_TERMINAL_SHUTDOWN_REGISTRY_H_
#define ERI_TERMINAL_SHUTDOWN_REGISTRY_H_

#include <glib-object.h>

#include <memory>
#include <vector>

// A process-terminal registry, not a reusable engine stop API.
//
// Tracking is weak so closing an ordinary secondary window does not keep its
// engine alive. Prepare() takes a final strong snapshot after the application
// loop has returned. Finish() disposes the engines synchronously and retains
// that snapshot until process exit. No GTK iteration or widget destruction is
// allowed after Finish(): Flutter's disposed wrapper no longer accepts view
// removal, even though the FlView objects may still exist.
class TerminalShutdownRegistry {
 public:
  TerminalShutdownRegistry();
  ~TerminalShutdownRegistry();

  TerminalShutdownRegistry(const TerminalShutdownRegistry&) = delete;
  TerminalShutdownRegistry& operator=(const TerminalShutdownRegistry&) = delete;

  bool Track(GObject* engine, GObject* view);
  bool Prepare();
  bool Finish();
  size_t engine_count() const { return engines_.size(); }

 private:
  struct Observation;
  enum class Phase { kRunning, kPrepared, kFinishing, kFinished };

  bool OnOwnerThread() const;

  GThread* owner_thread_;
  Phase phase_ = Phase::kRunning;
  std::vector<std::unique_ptr<Observation>> observations_;
  // Plain pointers deliberately have no unref deleter. Finish is terminal:
  // releasing views after disposing their engines would call remove_view on a
  // disposed Flutter wrapper. The OS reclaims these stopped wrappers at exit.
  std::vector<GObject*> engines_;
  std::vector<GObject*> views_;
};

#endif  // ERI_TERMINAL_SHUTDOWN_REGISTRY_H_
