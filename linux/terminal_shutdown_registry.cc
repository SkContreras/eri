#include "terminal_shutdown_registry.h"

#include <algorithm>

struct TerminalShutdownRegistry::Observation {
  Observation(GObject* engine_object, GObject* view_object) {
    g_weak_ref_init(&engine, engine_object);
    g_weak_ref_init(&view, view_object);
  }
  ~Observation() {
    g_weak_ref_clear(&engine);
    g_weak_ref_clear(&view);
  }

  GWeakRef engine;
  GWeakRef view;
};

TerminalShutdownRegistry::TerminalShutdownRegistry()
    : owner_thread_(g_thread_self()) {}

TerminalShutdownRegistry::~TerminalShutdownRegistry() {
  if (phase_ != Phase::kFinished) {
    for (GObject* view : views_) {
      g_object_unref(view);
    }
    for (GObject* engine : engines_) {
      g_object_unref(engine);
    }
  }
}

bool TerminalShutdownRegistry::OnOwnerThread() const {
  return g_thread_self() == owner_thread_;
}

bool TerminalShutdownRegistry::Track(GObject* engine, GObject* view) {
  if (!OnOwnerThread() || phase_ != Phase::kRunning || !G_IS_OBJECT(engine) ||
      !G_IS_OBJECT(view)) {
    return false;
  }

  // Prune engines that have already shut down normally. Repeated realizes of a
  // view do not create duplicate observations.
  for (auto it = observations_.begin(); it != observations_.end();) {
    g_autoptr(GObject) observed_engine =
        G_OBJECT(g_weak_ref_get(&(*it)->engine));
    if (observed_engine == nullptr) {
      it = observations_.erase(it);
      continue;
    }
    g_autoptr(GObject) observed_view = G_OBJECT(g_weak_ref_get(&(*it)->view));
    if (observed_engine == engine && observed_view == view) {
      return true;
    }
    ++it;
  }

  observations_.emplace_back(new Observation(engine, view));
  return true;
}

bool TerminalShutdownRegistry::Prepare() {
  if (!OnOwnerThread() || phase_ == Phase::kFinishing) {
    return false;
  }
  if (phase_ != Phase::kRunning) {
    return true;
  }

  for (const auto& observation : observations_) {
    GObject* engine = G_OBJECT(g_weak_ref_get(&observation->engine));
    if (engine != nullptr) {
      if (std::find(engines_.begin(), engines_.end(), engine) == engines_.end()) {
        engines_.push_back(engine);
      } else {
        g_object_unref(engine);
      }
    }
    GObject* view = G_OBJECT(g_weak_ref_get(&observation->view));
    if (view != nullptr) {
      if (std::find(views_.begin(), views_.end(), view) == views_.end()) {
        views_.push_back(view);
      } else {
        g_object_unref(view);
      }
    }
  }
  observations_.clear();
  phase_ = Phase::kPrepared;
  return true;
}

bool TerminalShutdownRegistry::Finish() {
  if (!OnOwnerThread() || phase_ == Phase::kRunning ||
      phase_ == Phase::kFinishing) {
    return false;
  }
  if (phase_ == Phase::kFinished) {
    return true;
  }

  // Set the guard before invoking a virtual dispose, which may synchronously
  // run plugin cleanup. Never dispatch the main context from this phase.
  phase_ = Phase::kFinishing;
  for (GObject* engine : engines_) {
    g_object_run_dispose(engine);
  }
  phase_ = Phase::kFinished;
  return true;
}
