import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/widgets/settings/settings_category_layout.dart';

void main(){
  for(final width in [320.0,560.0,1280.0]){
    testWidgets('categories at $width keep navigation responsive and build only selected content',(tester)async{
      tester.view.devicePixelRatio=1;
      tester.view.physicalSize=Size(width,800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var builds=0;
      await tester.pumpWidget(MaterialApp(
        builder:(context,child)=>MediaQuery(data:MediaQuery.of(context).copyWith(textScaler:const TextScaler.linear(1.4)),child:child!),
        home:Scaffold(body:SettingsCategoryLayout(title:'Ajustes',description:'Configura ERI',categories:[
          SettingsCategory('general','General',Icons.settings,()=>[
            const SettingsSection(title:'General settings',subTitle:'Language, appearance and updates',content:Text('General control')),
          ]),
          SettingsCategory('storage','Descargas y datos',Icons.download,(){
            builds++;
            return [const SettingsSection(title:'Storage settings',subTitle:'Downloaded episodes and offline index',
              content:Text('Storage control'))];
          }),
        ]))));
      await tester.pumpAndSettle();
      expect(builds,0);
      expect(find.text('General control'),findsOneWidget);
      if(width>=920){
        await tester.tap(find.byKey(const ValueKey('settings-nav-storage')));
      }else{
        await tester.tap(find.byKey(const ValueKey('settings-category-selector')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Descargas y datos').last);
      }
      await tester.pumpAndSettle();
      expect(builds,greaterThan(0));expect(find.text('General control'),findsNothing);
      expect(find.text('Storage control'),findsOneWidget);
      expect(tester.takeException(),isNull);
    });
  }
}
