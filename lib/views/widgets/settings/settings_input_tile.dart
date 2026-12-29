import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'dart:io';
import 'package:jiruhub/views/widgets/settings/settings_tile.dart';

/// A draft is never applied by typing. Save once, await persistence, and keep
/// the editor open on errors; Cancel leaves the previous value untouched.
class SettingsIntpuTile extends StatefulWidget {
  const SettingsIntpuTile({super.key,this.icon,required this.title,
    required this.onChanged,required this.buildText,required this.buildSubtitle,
    this.trailing=const Icon(Icons.edit_outlined),this.isCard=false,
    this.obscureText=false,this.validator,this.enabled=true});
  final Widget? icon;
  final String title;
  final String Function() buildSubtitle,buildText;
  final Widget trailing;
  final FutureOr<void> Function(String) onChanged;
  final String? Function(String)? validator;
  final bool isCard,obscureText,enabled;
  @override
  State<SettingsIntpuTile> createState()=>_SettingsIntpuTileState();
}
class _SettingsIntpuTileState extends State<SettingsIntpuTile>{
  bool _editing=false;
  Future<void> _edit()async{
    if(_editing||!widget.enabled)return;
    setState(()=>_editing=true);
    try{
      Widget dialog(BuildContext context,bool desktop)=>_SettingsEditDialog(
        title:widget.title,initial:widget.buildText(),obscure:widget.obscureText,
        save:widget.onChanged,validator:widget.validator,desktop:desktop);
      if(Platform.isAndroid){
        await showDialog<void>(context:context,barrierDismissible:false,builder:(c)=>dialog(c,false));
      }else{
        await fluent.showDialog<void>(context:context,barrierDismissible:false,builder:(c)=>dialog(c,true));
      }
    }finally{if(mounted)setState(()=>_editing=false);}
  }
  @override
  Widget build(BuildContext context)=>SettingsTile(isCard:widget.isCard,icon:widget.icon,
    title:widget.title,buildSubtitle:widget.buildSubtitle,trailing:widget.trailing,compactTrailing:true,
    onTap:widget.enabled&&!_editing?_edit:null);
}

class _SettingsEditDialog extends StatefulWidget{
  const _SettingsEditDialog({required this.title,required this.initial,
    required this.obscure,required this.save,required this.desktop,this.validator});
  final String title,initial;
  final bool obscure,desktop;
  final FutureOr<void> Function(String) save;
  final String? Function(String)? validator;
  @override
  State<_SettingsEditDialog> createState()=>_SettingsEditDialogState();
}
class _SettingsEditDialogState extends State<_SettingsEditDialog>{
  late final _controller=TextEditingController(text:widget.initial);
  bool _saving=false;
  String? _error;
  Future<void> _save()async{
    if(_saving)return;
    final value=_controller.text;
    final error=widget.validator?.call(value);
    if(error!=null){setState(()=>_error=error);return;}
    setState((){_saving=true;_error=null;});
    try{
      if(value!=widget.initial)await widget.save(value);
      if(mounted){setState(()=>_saving=false);Navigator.of(context).pop();}
    }catch(_){
      if(mounted)setState((){_saving=false;_error='settings.save-failed'.i18n;});
    }
  }
  @override
  void dispose(){_controller.dispose();super.dispose();}
  @override
  Widget build(BuildContext context){
    final input=widget.desktop?fluent.TextBox(key:const ValueKey('settings-edit-input'),
      controller:_controller,enabled:!_saving,autofocus:true,obscureText:widget.obscure,
      autocorrect:!widget.obscure,enableSuggestions:!widget.obscure,onSubmitted:(_)=>_save()):
      TextField(key:const ValueKey('settings-edit-input'),controller:_controller,enabled:!_saving,
        autofocus:true,obscureText:widget.obscure,autocorrect:!widget.obscure,
        enableSuggestions:!widget.obscure,onSubmitted:(_)=>_save());
    final content=Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      input,if(_error!=null)Padding(padding:const EdgeInsets.only(top:8),child:Text(_error!,
        style:TextStyle(color:Theme.of(context).colorScheme.error))),
      if(_saving)const Padding(padding:EdgeInsets.only(top:10),child:LinearProgressIndicator()),
    ]);
    return PopScope(canPop:!_saving,child:widget.desktop?fluent.ContentDialog(
      constraints:const BoxConstraints(maxWidth:480),title:Text(widget.title),content:content,
      actions:[fluent.Button(onPressed:_saving?null:()=>Navigator.of(context).pop(),child:Text('common.cancel'.i18n)),
        fluent.FilledButton(key:const ValueKey('settings-edit-save'),onPressed:_saving?null:_save,child:Text('common.save'.i18n))]):
      AlertDialog(scrollable:true,title:Text(widget.title),content:content,
        actions:[TextButton(onPressed:_saving?null:()=>Navigator.of(context).pop(),child:Text('common.cancel'.i18n)),
          FilledButton(key:const ValueKey('settings-edit-save'),onPressed:_saving?null:_save,child:Text('common.save'.i18n))]));
  }
}
