import 'dart:io';
import 'package:flutter/material.dart';
import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:get/get.dart';
import 'package:jiruhub/controllers/bt_dialog_controller.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/button.dart';
import 'package:jiruhub/views/widgets/progress.dart';

class BTDialog extends StatefulWidget{
  const BTDialog({super.key});
  @override
  State<BTDialog> createState()=>_BTDialogState();
}
class _BTDialogState extends State<BTDialog>{
  late final BTDialogController c;
  @override
  void initState(){super.initState();c=Get.put(BTDialogController());}
  @override
  void dispose(){Get.delete<BTDialogController>();super.dispose();}
  Widget _content(BuildContext context){
    final busy=c.busy;
    return Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
      if(c.initializing.value)Text('settings.checking'.i18n)
      else Text((!c.isInstalled.value?'bt-server.not-installed':c.isRuning.value?'bt-server.running':'bt-server.stopped').i18n),
      if(c.version.value.isNotEmpty||c.remoteVersion.value.isNotEmpty)
        Padding(padding:const EdgeInsets.only(top:8),child:Wrap(spacing:12,runSpacing:4,children:[
          if(c.version.value.isNotEmpty)Text('BT-Server ${c.version.value}'),
          if(c.remoteVersion.value.isNotEmpty)Text('${c.remoteVersion.value} · GitHub'),
        ])),
      if(c.error.value.isNotEmpty)Padding(padding:const EdgeInsets.only(top:8),
        child:Text(c.error.value,style:TextStyle(color:Theme.of(context).colorScheme.error))),
      if(c.isDownloading.value)Padding(padding:const EdgeInsets.symmetric(vertical:12),
        child:SizedBox(width:double.infinity,child:ProgressBar(value:c.progress.value)))
      else if(busy)const Padding(padding:EdgeInsets.symmetric(vertical:12),child:LinearProgressIndicator())
      else Padding(padding:const EdgeInsets.only(top:16),child:Wrap(spacing:8,runSpacing:8,children:[
        if(!c.isInstalled.value)PlatformFilledButton(onPressed:()=>c.downloadOrUpgradeServer(context),
          child:Text('common.install'.i18n))
        else ...[
          if(c.isRuning.value)PlatformFilledButton(onPressed:c.stop,child:Text('bt-server.stop'.i18n))
          else PlatformFilledButton(onPressed:c.start,child:Text('bt-server.start'.i18n)),
          if(c.hasUpdate.value)PlatformButton(onPressed:()=>c.downloadOrUpgradeServer(context),child:Text('bt-server.upgrade'.i18n)),
          PlatformButton(onPressed:c.uninstall,child:Text('common.uninstall'.i18n)),
        ],
      ])),
    ]);
  }
  @override
  Widget build(BuildContext context)=>Obx((){
    final busy=c.busy;
    final content=_content(context);
    final close=PlatformTextButton(onPressed:busy?null:()=>Navigator.of(context).pop(),child:Text('common.close'.i18n));
    return PopScope(canPop:!busy,child:Platform.isAndroid?
      AlertDialog(scrollable:true,title:const Text('BT-Server'),content:content,actions:[close]):
      fluent.ContentDialog(title:const Text('BT-Server'),content:content,actions:[close]));
  });
}
