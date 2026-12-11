import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/main_controller.dart';
import 'package:jiruhub/utils/bt_server.dart';
import 'package:jiruhub/utils/i18n.dart';

class BTDialogController extends GetxController{
  final isInstalled=false.obs,isDownloading=false.obs,working=false.obs,initializing=true.obs;
  final progress=0.0.obs;
  final hasUpdate=false.obs;
  final remoteVersion=''.obs,error=''.obs;
  final _mainController=Get.find<MainController>();
  late final isRuning=_mainController.btServerisRunning;
  late final version=_mainController.btServerVersion;
  Worker? _versionWorker;
  bool get busy=>initializing.value||working.value||isDownloading.value;
  void _refreshUpdate(){
    hasUpdate.value=isInstalled.value&&version.value.isNotEmpty&&remoteVersion.value.isNotEmpty&&version.value!=remoteVersion.value;
  }
  @override
  void onInit(){
    super.onInit();
    _versionWorker=everAll([isInstalled,isRuning,version,remoteVersion],(_)=>_refreshUpdate());
    unawaited(_initialize());
  }
  Future<void> _initialize()async{
    try{
      final installed=await BTServerUtils.isInstalled();
      if(isClosed)return;
      isInstalled.value=installed;
      await BTServerUtils.checkServer();
      final remote=await BTServerUtils.getRemoteVersion().timeout(const Duration(seconds:12),onTimeout:()=>version.value);
      if(!isClosed)remoteVersion.value=remote;
    }catch(_){if(!isClosed)error.value='settings.action-failed'.i18n;}
    finally{if(!isClosed){initializing.value=false;_refreshUpdate();}}
  }
  Future<void> _run(Future<void> Function() action)async{
    if(busy||isClosed)return;
    working.value=true;error.value='';
    try{await action();}
    catch(_){if(!isClosed)error.value='settings.action-failed'.i18n;}
    finally{
      if(!isClosed){
        try{isInstalled.value=await BTServerUtils.isInstalled();}catch(_){}
        working.value=false;_refreshUpdate();
      }
    }
  }
  Future<void> start()=>_run(()async{
    await BTServerUtils.startServer();
    for(var n=0;n<4&&!isRuning.value;n++){
      await Future<void>.delayed(const Duration(milliseconds:500));
      await BTServerUtils.checkServer();
    }
    if(!isRuning.value)throw StateError('Server did not start');
  });
  Future<void> stop()=>_run(()async{
    await BTServerUtils.stopServer();
    await BTServerUtils.checkServer();
    if(isRuning.value)throw StateError('Server is still running');
  });
  Future<void> uninstall()=>_run(()async{
    await BTServerUtils.uninstall();
    if(await BTServerUtils.isInstalled())throw StateError('Uninstall failed');
  });
  Future<void> downloadOrUpgradeServer(BuildContext context)=>_run(()async{
    progress.value=0;
    isDownloading.value=true;
    try{
      await BTServerUtils.stopServer();
      await BTServerUtils.checkServer();
      if(isRuning.value)throw StateError('Stop the external server before replacing its binary');
      await BTServerUtils.downloadLatestBTServer(onReceiveProgress:(received,total){
        if(!isClosed&&total>0)progress.value=(received/total).clamp(0.0,1.0).toDouble();
      });
      if(!await BTServerUtils.isInstalled())throw StateError('Install failed');
      await BTServerUtils.checkServer();
    }finally{if(!isClosed)isDownloading.value=false;}
  });
  @override
  void onClose(){_versionWorker?.dispose();super.onClose();}
}
