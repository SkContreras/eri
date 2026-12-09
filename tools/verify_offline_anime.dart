import 'dart:convert';
import 'dart:io';
import 'package:jiruhub/data/services/offline_anime_index.dart';

/// Real upstream snapshot smoke test. No video extensions or personal data.
Future<void> main(List<String> args)async{
  if(args.length!=1)throw ArgumentError('Usage: verify_offline_anime.dart snapshot.jsonl');
  final source=File(args.single);
  final temp=await Directory.systemTemp.createTemp('manami-smoke-');
  try{
    final count=await OfflineAnimeIndex.build(source,temp,minRecords:1000);
    final index=OfflineAnimeIndex(temp);
    var checked=0;
    await for(final line in source.openRead().transform(utf8.decoder).transform(const LineSplitter())){
      final row=OfflineAnimeIdentity.parse(jsonDecode(line));
      if(row==null||row.anilist==null||row.mal==null||row.anidb==null)continue;
      final a=await index.byId('anilist',row.anilist!),m=await index.byId('mal',row.mal!),d=await index.byId('anidb',row.anidb!);
      if(a==null||m==null||d==null)continue; // cross-provider ambiguity is valid
      if(a.mal!=row.mal||m.anilist!=row.anilist||d.anilist!=row.anilist)throw StateError('Cross-ID mismatch');
      checked++;
      if(checked>=20)break;
    }
    if(checked<20)throw StateError('Insufficient cross-provider records');
    stdout.writeln('Indexed $count releases and verified $checked independent cross-ID records.');
  }finally{await temp.delete(recursive:true);}
}
