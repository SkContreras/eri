import 'package:jiruhub/edition.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:get/get.dart';
import 'package:jiruhub/utils/bt_server.dart';

// 全局 Controller
class MainController extends GetxController {
  final selectedTab = 0.obs;

  void changeTab(int i) {
    selectedTab.value = i;
  }

  final actions = <Widget>[].obs;
  Object? _owner;
  int _revision = 0;

  void showDetailActions(Object owner, List<Widget> items) {
    _owner = owner;
    _publish(items);
  }

  void clearDetailActions(Object owner) {
    if (!identical(owner, _owner)) return;
    _owner = null;
    _publish(const []);
  }

  void _publish(List<Widget> items) {
    final revision = ++_revision;
    final scheduler = SchedulerBinding.instance;
    scheduler.addPostFrameCallback((_) {
      if (!isClosed && revision == _revision) actions.assignAll(items);
    });
    // A post-frame callback alone does not request a frame on an idle tab.
    scheduler.ensureVisualUpdate();
  }

  @override
  void onReady() {
    super.onReady();
    if (!isTvEdition) BTServerUtils.checkServer();
  }

  @override
  void onClose() {
    if (!isTvEdition) BTServerUtils.stopMonitoring(this);
    super.onClose();
  }

  final btServerVersion = "".obs;
  final btServerisRunning = false.obs;
}
