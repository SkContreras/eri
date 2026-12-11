#include "terminal_shutdown_registry.h"

#include <glib.h>

namespace {

struct Probe {
  int engine_disposes = 0;
  int view_finalizes = 0;
  bool worker_exited = false;
  TerminalShutdownRegistry* reenter_registry = nullptr;
  bool reentrant_finish_rejected = false;
  GMutex mutex;
  GCond cond;
  bool stop_worker = false;
};

typedef struct _TestEngine {
  GObject parent_instance;
  Probe* probe;
  GThread* worker;
} TestEngine;

typedef struct _TestEngineClass {
  GObjectClass parent_class;
} TestEngineClass;

G_DEFINE_TYPE(TestEngine, test_engine, G_TYPE_OBJECT)

void test_engine_dispose(GObject* object) {
  auto* self = reinterpret_cast<TestEngine*>(object);
  if (self->probe != nullptr) {
    ++self->probe->engine_disposes;
    if (self->probe->reenter_registry != nullptr) {
      self->probe->reentrant_finish_rejected =
          !self->probe->reenter_registry->Finish();
    }
    if (self->worker != nullptr) {
      g_mutex_lock(&self->probe->mutex);
      self->probe->stop_worker = true;
      g_cond_signal(&self->probe->cond);
      g_mutex_unlock(&self->probe->mutex);
      g_thread_join(self->worker);
      self->worker = nullptr;
    }
  }
  G_OBJECT_CLASS(test_engine_parent_class)->dispose(object);
}

void test_engine_class_init(TestEngineClass* klass) {
  G_OBJECT_CLASS(klass)->dispose = test_engine_dispose;
}

void test_engine_init(TestEngine*) {}

GObject* new_engine(Probe* probe) {
  auto* engine = reinterpret_cast<TestEngine*>(
      g_object_new(test_engine_get_type(), nullptr));
  engine->probe = probe;
  return G_OBJECT(engine);
}

void view_finalized(gpointer data, GObject*) {
  ++static_cast<Probe*>(data)->view_finalizes;
}

GObject* new_view(GObject* engine, Probe* probe) {
  GObject* view = G_OBJECT(g_object_new(G_TYPE_OBJECT, nullptr));
  g_object_set_data_full(view, "engine", g_object_ref(engine), g_object_unref);
  g_object_weak_ref(view, view_finalized, probe);
  return view;
}

void closed_secondary_is_not_retained() {
  Probe probe;
  TerminalShutdownRegistry registry;
  GObject* engine = new_engine(&probe);
  GObject* view = new_view(engine, &probe);
  g_assert_true(registry.Track(engine, view));
  g_object_unref(engine);
  g_object_unref(view);
  g_assert_cmpint(probe.view_finalizes, ==, 1);
  g_assert_cmpint(probe.engine_disposes, ==, 1);
  g_assert_true(registry.Prepare());
  g_assert_cmpuint(registry.engine_count(), ==, 0);
  g_assert_true(registry.Finish());
  g_assert_cmpint(probe.engine_disposes, ==, 1);
}

void snapshot_and_dispose_are_terminal_and_idempotent() {
  // The production contract deliberately pins stopped wrappers until process
  // exit. A subprocess lets this test assert that lifetime without introducing
  // artificial widget teardown after Finish.
  if (!g_test_subprocess()) {
    g_test_trap_subprocess(nullptr, 5 * G_USEC_PER_SEC, G_TEST_SUBPROCESS_DEFAULT);
    g_test_trap_assert_passed();
    return;
  }

  Probe probe;
  TerminalShutdownRegistry registry;
  GObject* engine = new_engine(&probe);
  GObject* first_view = new_view(engine, &probe);
  GObject* second_view = new_view(engine, &probe);
  g_assert_false(registry.Finish());
  g_assert_true(registry.Track(engine, first_view));
  g_assert_true(registry.Track(engine, first_view));
  g_assert_true(registry.Track(engine, second_view));
  g_assert_true(registry.Prepare());
  g_assert_true(registry.Prepare());
  g_assert_cmpuint(registry.engine_count(), ==, 1);
  g_assert_false(registry.Track(engine, first_view));
  g_object_unref(first_view);
  g_object_unref(second_view);
  g_object_unref(engine);
  g_assert_cmpint(probe.engine_disposes, ==, 0);
  g_assert_cmpint(probe.view_finalizes, ==, 0);

  probe.reenter_registry = &registry;
  g_assert_true(registry.Finish());
  g_assert_true(registry.Finish());
  g_assert_true(probe.reentrant_finish_rejected);
  g_assert_cmpint(probe.engine_disposes, ==, 1);
  g_assert_cmpint(probe.view_finalizes, ==, 0);
}

gpointer worker_main(gpointer data) {
  auto* probe = static_cast<Probe*>(data);
  g_mutex_lock(&probe->mutex);
  while (!probe->stop_worker) {
    g_cond_wait(&probe->cond, &probe->mutex);
  }
  probe->worker_exited = true;
  g_mutex_unlock(&probe->mutex);
  return nullptr;
}

gboolean forbidden_idle(gpointer data) {
  *static_cast<bool*>(data) = true;
  return G_SOURCE_REMOVE;
}

void waits_for_dispose_without_dispatching_events() {
  if (!g_test_subprocess()) {
    g_test_trap_subprocess(nullptr, 5 * G_USEC_PER_SEC, G_TEST_SUBPROCESS_DEFAULT);
    g_test_trap_assert_passed();
    return;
  }

  Probe probe;
  g_mutex_init(&probe.mutex);
  g_cond_init(&probe.cond);
  GObject* engine = new_engine(&probe);
  reinterpret_cast<TestEngine*>(engine)->worker =
      g_thread_new("test-engine", worker_main, &probe);
  GObject* view = new_view(engine, &probe);
  TerminalShutdownRegistry registry;
  g_assert_true(registry.Track(engine, view));
  g_assert_true(registry.Prepare());

  bool idle_dispatched = false;
  const guint source = g_idle_add(forbidden_idle, &idle_dispatched);
  g_assert_true(registry.Finish());
  g_assert_true(probe.worker_exited);
  g_assert_false(idle_dispatched);
  g_assert_true(g_source_remove(source));
  g_assert_cmpint(probe.view_finalizes, ==, 0);
  g_cond_clear(&probe.cond);
  g_mutex_clear(&probe.mutex);
}

}  // namespace

int main(int argc, char** argv) {
  g_test_init(&argc, &argv, nullptr);
  g_test_add_func("/shutdown/closed-secondary-is-not-retained",
                  closed_secondary_is_not_retained);
  g_test_add_func("/shutdown/terminal-snapshot-is-idempotent",
                  snapshot_and_dispose_are_terminal_and_idempotent);
  g_test_add_func("/shutdown/synchronous-without-event-dispatch",
                  waits_for_dispose_without_dispatching_events);
  return g_test_run();
}
