import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/views/widgets/home/hero_artwork.dart';
import 'package:jiruhub/data/providers/hero_tmdb_artwork.dart';

void main() {
  test('small images keep aspect ratio and avoid excessive upscaling', () {
    final size = heroArtworkSize(const Size(320,180), const Size(1280,720), 1);
    expect(size.width, closeTo(432, .001));
    expect(size.height, closeTo(243, .001));
    expect(size.width / size.height, closeTo(16/9, .001));
  });
  test('high DPI limits physical enlargement', () {
    final size = heroArtworkSize(const Size(320,180), const Size(1280,720), 2);
    expect(size.width, closeTo(216,.001));
  });
  test('large artwork covers viewport without distortion', () {
    final size = heroArtworkSize(const Size(1920,1080),const Size(960,540),1);
    expect(size,const Size(960,540));
  });
  test('poster contain preserves proportions', () {
    final size = heroArtworkSize(const Size(600,900),const Size(300,400),1,cover:false);
    expect(size.height,closeTo(400,.001));
    expect(size.width,closeTo(266.6667,.001));
  });
  test('TMDB match requires unique Japanese animated title and year', () {
    Map<String, Object?> row(int id, {String year = '2024', String lang = 'ja'}) => {
      'id':id,'name':'Example','first_air_date':'$year-01-01',
      'original_language':lang,'genre_ids':[16], 'adult':false,
    };
    expect(HeroTmdbArtwork.exactMatch([row(1),row(2,year:'2023')],['Example'],2024,'tv'),1);
    expect(HeroTmdbArtwork.exactMatch([row(1),row(2)],['Example'],2024,'tv'),isNull);
    expect(HeroTmdbArtwork.exactMatch([row(1),row(1)],['Example'],2024,'tv'),1);
    expect(HeroTmdbArtwork.exactMatch([row(1,lang:'en')],['Example'],2024,'tv'),isNull);
  });
  test('ties use the first valid image, and backgrounds prefer no text', () {
    final rows = [
      {'file_path':'/en.png','width':4000,'height':600,'iso_639_1':'en'},
      {'file_path':'/tall.png','width':2000,'height':2000},
      {'file_path':'/bad.png','width':double.infinity,'height':2},
      {'file_path':'/invalid.jpeg','width':6000,'height':600},
      for (var i = 0; i < 50; i++)
        {'file_path':'/image$i.png','width':1920,'height':1080},
    ];
    expect(HeroTmdbArtwork.chooseImage(rows, 'es', logo:false),
      'https://image.tmdb.org/t/p/w1280/image0.png');
    expect(HeroTmdbArtwork.chooseImage(rows, 'es', logo:true),
      'https://image.tmdb.org/t/p/w500/en.png');
  });

  test('choose preferred language PNG logo and suitable backdrop', () {
    final rows = [
      {'file_path':'/en.png','width':1000,'height':500,'iso_639_1':'en'},
      {'file_path':'/es.png','width':500,'height':250,'iso_639_1':'es'},
      {'file_path':'/invalid.svg','width':2000,'height':500,'iso_639_1':'es'},
    ];
    expect(HeroTmdbArtwork.chooseImage(rows,'es',logo:true),
      'https://image.tmdb.org/t/p/w500/es.png');
    expect(HeroTmdbArtwork.chooseImage([{'file_path':'/tiny.jpg','width':320,'height':180}],'es',logo:false),isNull);
  });
}
