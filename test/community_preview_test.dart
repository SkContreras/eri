import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jiruhub/controllers/palette_controller.dart';
import 'package:jiruhub/data/services/news_extension.dart';
import 'package:jiruhub/services/profiles/community.dart';
import 'package:jiruhub/services/profiles/vault.dart';
import 'package:jiruhub/views/pages/main_page.dart';
import 'package:jiruhub/views/pages/news_page.dart';

class _Preview extends Community {
  _Preview() {
    code='ABCDEF123456';
    name='Eri';
    contacts=[{'name':'Luna','kind':'friend'}];
  }
  @override
  Future<Json> forum(String action,Json args) async => {
    'feedVersion':2,
    'entries': [
      {'id':3,'name':'Luna','topic':'feed','isFriend':true,'replies':4,
        'authorKey':'e553c931-3a0b-4d11-8d3d-0123456789ab',
        'text':'¿Qué serie volverían a ver por su música? Estoy armando una lista para el fin de semana.   #BandasSonoras',
        'created':DateTime.now().subtract(const Duration(minutes:8)).toIso8601String()},
      {'id':2,'name':'Nico','topic':'feed','replies':2,
        'authorKey':'2553c931-3a0b-4d11-8d3d-0123456789ab',
        'text':'¿Alguien más se queda hasta el final de los créditos?   #Cine'},
    ],
  };
}

void main() {
  final enabled=Platform.environment['ERI_WALL_PREVIEW']=='1';
  testWidgets('render the Spanish wall with local examples', (tester) async {
    Get.put(PaletteController());
    addTearDown(()=>Get.reset());
    tester.view.devicePixelRatio=1;
    tester.view.physicalSize=const Size(1440,1100);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late ui.Image scene;
    await tester.runAsync(() async {
      final fonts=FontLoader('PreviewSans');
      for(final file in ['DejaVuSans.ttf','DejaVuSans-Bold.ttf']) {
        fonts.addFont(Future.value(ByteData.sublistView(File('/usr/share/fonts/truetype/dejavu/$file').readAsBytesSync())));
      }
      await fonts.load();
      final icons=FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
      final codec=await ui.instantiateImageCodec(File('assets/images/scene-example.webp').readAsBytesSync());
      scene=(await codec.getNextFrame()).image;
      codec.dispose();
    });
    addTearDown(()=>scene.dispose());
    final key=GlobalKey();
    final sources=[for(final row in [('SomosKudasai','somoskudasai.com'),('Okami Sama TV','okamisamatv.com')])
      NewsExtension.fromJson({'name':row.$1,'home':'https://' + row.$2 + '/',
          'article':'article','headline':'a','icon':'','imageHosts':<String>[],'batch':12})];
    final wall=NewsPage(community:_Preview(),sources:sources,
      bannerBuilder:(_)=>RawImage(image:scene,fit:BoxFit.cover),
      fetch:(s,_) async =>NewsBatch([NewsStory(s,
        s==sources.first ? 'El arte de contar una historia a través del color' : 'Agenda de estrenos de la semana',
        s.home.resolve('/ejemplo/'),s.home.resolve('/escena.webp'),
        DateTime.now().subtract(const Duration(minutes:25)),category:'Cine',
        summary:'Una mirada a los fondos, la iluminación y los pequeños detalles que dan vida a las escenas de animación.')],false));
    await tester.pumpWidget(MaterialApp(debugShowCheckedModeBanner:false,
      locale:const Locale('es'), supportedLocales:const [Locale('es')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme:ThemeData(fontFamily:'PreviewSans',useMaterial3:true,
        colorScheme:ColorScheme.fromSeed(seedColor:const Color(0xff61cdea),brightness:Brightness.dark)),
      home:Scaffold(body:RepaintBoundary(key:key,child:DecoratedBox(
        decoration:const BoxDecoration(gradient:LinearGradient(
          colors:[Color(0xff0e2131),Color(0xff131b2b),Color(0xff28162e)],
          begin:Alignment.topLeft,end:Alignment.bottomRight)),
        child:Column(children:[
          const Padding(padding:EdgeInsets.fromLTRB(24,14,24,10),
            child:Row(children:[Text('eri',style:TextStyle(fontWeight:FontWeight.bold,fontSize:20)),
              Spacer(),Text('Vista de prueba  ·  Datos de ejemplo',style:TextStyle(fontSize:13,color:Colors.white70))])),
          Expanded(child:Row(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            DesktopSideRail(selected:9,onSelect:(_){}),Expanded(child:wall),
          ])),
        ]))))));
    await tester.pumpAndSettle();
    expect(find.text('Comunidad y noticias'),findsOneWidget);
    expect(find.byType(RawImage),findsWidgets);
    // TextButton must retain the application font when overriding size.
    final save = find.text('Guardar').first;
    expect(DefaultTextStyle.of(tester.element(save)).style.fontFamily,'PreviewSans');
    expect(tester.takeException(),isNull);
    final boundary=key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final img=await boundary.toImage();
      final bytes=await img.toByteData(format:ui.ImageByteFormat.png);
      final dir=Platform.environment['RUNNER_TEMP']!;
      File('$dir/eri-comunidad.png').writeAsBytesSync(bytes!.buffer.asUint8List());
      img.dispose();
    });
  },skip:!enabled);
}
