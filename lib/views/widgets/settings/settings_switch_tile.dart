import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:jiruhub/utils/i18n.dart';
import 'package:jiruhub/views/widgets/settings/settings_tile.dart';
import 'package:jiruhub/views/widgets/platform_widget.dart';

class SettingsSwitchTile extends StatefulWidget {
  const SettingsSwitchTile({super.key,this.icon,required this.title,
    required this.buildValue,required this.onChanged,this.buildSubtitle,
    this.isCard=false,this.enabled=true});
  final Widget? icon;
  final String title;
  final String Function()? buildSubtitle;
  final bool Function() buildValue;
  final FutureOr<void> Function(bool) onChanged;
  final bool isCard,enabled;
  @override
  State<SettingsSwitchTile> createState()=>_SettingsSwitchTileState();
}

class _SettingsSwitchTileState extends State<SettingsSwitchTile>{
  bool _saving=false,_failed=false;
  Future<void> _change(bool value)async{
    if(_saving||!widget.enabled||value==widget.buildValue())return;
    setState((){_saving=true;_failed=false;});
    try{await widget.onChanged(value);}
    catch(_){if(mounted)setState(()=>_failed=true);}
    finally{if(mounted)setState(()=>_saving=false);}
  }
  @override
  Widget build(BuildContext context){
    final value=widget.buildValue();
    return SettingsTile(isCard:widget.isCard,icon:widget.icon,title:widget.title,compactTrailing:true,
      buildSubtitle:()=>[if(widget.buildSubtitle!=null)widget.buildSubtitle!(),
        if(_failed)'settings.save-failed'.i18n].join('\n'),
      onTap:widget.enabled&&!_saving?()=>_change(!widget.buildValue()):null,
      trailing:_saving?const SizedBox(width:22,height:22,child:CircularProgressIndicator(strokeWidth:2)):
        PlatformWidget(androidWidget:Switch(value:value,onChanged:widget.enabled?_change:null),
          desktopWidget:fluent.ToggleSwitch(checked:value,onChanged:widget.enabled?_change:null)));
  }
}
