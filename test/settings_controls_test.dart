import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart' as fluent;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/widgets/settings/settings_input_tile.dart';
import 'package:jiruhub/views/widgets/settings/settings_radios_tile.dart';
import 'package:jiruhub/views/widgets/settings/settings_switch_tile.dart';
import 'package:jiruhub/views/widgets/settings/settings_tile.dart';

Widget frame(Widget child)=>fluent.FluentApp(home:Material(
  child:Center(child:SizedBox(width:560,child:SingleChildScrollView(child:child)))));

void main(){
  testWidgets('switch awaits persistence and ignores repeated taps', (tester)async{
    var enabled=false,calls=0;
    final gate=Completer<void>();
    await tester.pumpWidget(frame(SettingsSwitchTile(title:'Metadata',
      buildValue:()=>enabled,onChanged:(value)async{calls++;await gate.future;enabled=value;})));
    await tester.tap(find.byType(fluent.ToggleSwitch));
    await tester.pump();
    expect(calls,1);expect(enabled,false);
    await tester.tap(find.text('Metadata'));
    await tester.pump();
    expect(calls,1);
    gate.complete();
    await tester.pumpAndSettle();
    expect(enabled,true);
    expect(tester.widget<fluent.ToggleSwitch>(find.byType(fluent.ToggleSwitch)).checked,true);
    expect(tester.takeException(),isNull);
  });
  testWidgets('failed switch save leaves persisted value and shows error', (tester)async{
    await tester.pumpWidget(frame(SettingsSwitchTile(title:'Metadata',
      buildValue:()=>false,onChanged:(_)async{throw StateError('write failed');})));
    await tester.tap(find.byType(fluent.ToggleSwitch));
    await tester.pumpAndSettle();
    expect(tester.widget<fluent.ToggleSwitch>(find.byType(fluent.ToggleSwitch)).checked,false);
    expect(find.textContaining('settings.save-failed'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
  testWidgets('obsolete dropdown value does not crash or silently change storage', (tester)async{
    var value='obsolete';
    var writes=0;
    await tester.pumpWidget(frame(SettingsRadiosTile<String>(title:'Player',
      itemNameValue:const {'Auto':'auto','Built-in':'built-in','Duplicate':'auto'},
      buildGroupValue:()=>value,applyValue:(v)async{writes++;value=v;})));
    final combo=find.byType(fluent.ComboBox<String>);
    expect(tester.widget<fluent.ComboBox<String>>(combo).value,isNull);
    expect(writes,0);
    await tester.tap(combo);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Auto').last);
    await tester.pumpAndSettle();
    expect(writes,1);expect(value,'auto');
    expect(tester.widget<fluent.ComboBox<String>>(combo).value,'auto');
    expect(tester.takeException(),isNull);
  });
  testWidgets('text editing is a draft, cancel discards it and save validates once', (tester)async{
    var value='original',writes=0;
    await tester.pumpWidget(frame(SettingsIntpuTile(title:'Repository',
      buildText:()=>value,buildSubtitle:()=>value,
      validator:(draft)=>draft.startsWith('https://')?null:'Invalid repository',
      onChanged:(draft)async{writes++;value=draft;})));
    Future<void> open()async{
      await tester.tap(find.text('Repository').first);
      await tester.pump();
      final editor=find.byKey(const ValueKey('settings-edit-input'));
      expect(editor,findsOneWidget);
      // SettingsTile keeps an indeterminate spinner while awaiting this modal.
      // Wait for the route transition rather than for every animation to stop.
      final route=ModalRoute.of(tester.element(editor))!;
      await tester.pump(route.transitionDuration);
      // AnimationStatus completes on the first frame after the duration boundary.
      await tester.pump(const Duration(milliseconds:16));
      expect(route.animation!.status,AnimationStatus.completed);
      expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text,value);
    }
    await open();
    await tester.enterText(find.byType(EditableText),'https://discard.example');
    expect(writes,0);
    await tester.tap(find.text('common.cancel'));
    await tester.pumpAndSettle();
    expect(value,'original');expect(writes,0);
    await open();
    await tester.enterText(find.byType(EditableText),'invalid');
    await tester.tap(find.byKey(const ValueKey('settings-edit-save')));
    // Validation updates in place; the tile remains busy until the modal closes.
    await tester.pump();
    expect(find.text('Invalid repository'),findsOneWidget);
    expect(writes,0);
    await tester.enterText(find.byType(EditableText),'https://valid.example');
    await tester.tap(find.byKey(const ValueKey('settings-edit-save')));
    await tester.pumpAndSettle();
    expect(value,'https://valid.example');expect(writes,1);
    expect(find.byKey(const ValueKey('settings-edit-input')),findsNothing);
    expect(tester.takeException(),isNull);
  });
  testWidgets('action is serialized and a failure is visible', (tester)async{
    var calls=0;
    final gate=Completer<void>();
    await tester.pumpWidget(frame(SettingsTile(title:'Import XML',
      onTap:()async{calls++;await gate.future;throw StateError('failed');})));
    await tester.tap(find.text('Import XML'));
    await tester.pump();
    await tester.tap(find.text('Import XML'));
    await tester.pump();
    expect(calls,1);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('settings.action-failed'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });
}
