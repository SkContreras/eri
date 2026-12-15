import 'package:jiruhub/models/extension.dart';

/// Stable integer storage keys: positive integers are the existing regular
/// episode IDs, zero is the explicitly numbered prologue, negative keys are
/// exact fractional numbers or numbered specials. Never use floating point.
class EpisodeOrdinal {
  const EpisodeOrdinal._(this.key);
  final int key;
  static const maxRegular=20000, _specialBase=21000000;
  bool get regular=>key>0&&key<=maxRegular;
  bool get special=>key<=-_specialBase;
  bool get irregular=>!regular;
  int? get regularNumber=>regular?key:null;
  int get order=>special?30000000+specialNumber!:regular?key*1000:-key;
  int? get specialNumber=>special?-key-_specialBase:null;
  String get label {
    if(special)return 'S${specialNumber}';
    if(regular||key==0)return '$key';
    final n=-key,whole=n~/1000,part=(n%1000).toString().padLeft(3,'0').replaceFirst(RegExp(r'0+$'),'');
    return '$whole.$part';
  }
  static EpisodeOrdinal? fromKey(int key){
    if(key>=0&&key<=maxRegular)return EpisodeOrdinal._(key);
    final n=-key;
    if(n>0&&n<=(maxRegular*1000+999)&&n%1000!=0)return EpisodeOrdinal._(key);
    if(n>_specialBase&&n<=_specialBase+9999)return EpisodeOrdinal._(key);
    return null;
  }
  static final _special=RegExp(r'^(?:s|special|especial|ova|oad)\s*0*(\d{1,4})$',caseSensitive:false);
  static final _single=RegExp(r'^(?:(?:episodio|episode|ep\.?|cap[ií]tulo|cap\.?)\s*)?(\d{1,5})(?:[.,](\d{1,3}))?$',caseSensitive:false);
  static EpisodeOrdinal? parse(String value,{bool specialGroup=false}){
    final text=value.trim().replaceFirst(RegExp(r'^(?:recap|resumen)\s+(?=\d+[.,]\d+$)',caseSensitive:false),'')
        .replaceFirst(RegExp(r'(?<=\d[.,]\d)\s*(?:[-:]\s*)?\(?(?:recap|resumen)\)?$',caseSensitive:false),'');
    final special=_special.firstMatch(text);
    if(special!=null){
      final n=int.parse(special.group(1)!);
      return n>0?fromKey(-_specialBase-n):null;
    }
    final match=_single.firstMatch(text);
    if(match==null)return null;
    final n=int.parse(match.group(1)!);
    if(n>maxRegular)return null;
    final fraction=int.parse((match.group(2)??'0').padRight(3,'0'));
    if(specialGroup)return fraction==0&&n==0?fromKey(0):fraction==0&&n<=9999?fromKey(-_specialBase-n):null;
    return fromKey(fraction==0?n:-(n*1000+fraction));
  }
  static EpisodeOrdinal? read(ExtensionEpisode ep,{bool specialGroup=false}){
    final explicit=ep.episodeOrdinal;
    final named=parse(ep.name,specialGroup:specialGroup);
    final numeric=ep.episodeNumber;
    if(explicit!=null){
      final parsed=parse(explicit,specialGroup:specialGroup);
      if(parsed==null||(named!=null&&named.key!=parsed.key))return null;
      if(numeric!=null&&parsed.regular&&parsed.key!=numeric)return null;
      return parsed;
    }
    if(named!=null){
      // A rounded legacy integer must not override an explicitly fractional label.
      if(numeric!=null&&named.regular&&named.key!=numeric)return null;
      return named;
    }
    // Ranges, parts and contradictory numbers need a reviewed mapping.
    if(RegExp(r'\d+\s*(?:[-–—+&/]|(?:part|parte)\b)\s*\d+',caseSensitive:false).hasMatch(ep.name))return null;
    return numeric==null?null:parse(numeric.toString(),specialGroup:specialGroup);
  }
}

enum EpisodeEdition { unknown, television, bluray, uncut, censored, extended }

final _editionPatterns=<EpisodeEdition,RegExp>{
  EpisodeEdition.bluray:RegExp(r'\b(?:blu[ -]?ray|bd)\b'),
  EpisodeEdition.television:RegExp(r'\b(?:tv|television|televisi[oó]n)\b'),
  EpisodeEdition.uncut:RegExp(r'\b(?:uncut|uncensored|sin censura)\b'),
  EpisodeEdition.censored:RegExp(r'\b(?:censored|censurada|censurado)\b'),
  EpisodeEdition.extended:RegExp(r'\b(?:extended|extendida|extendido)\b'),
};

EpisodeEdition episodeEdition(ExtensionEpisode episode,ExtensionEpisodeGroup group,String title){
  final value=(episode.edition??group.edition??'${group.title} $title').toLowerCase();
  var found=EpisodeEdition.unknown;
  for(final entry in _editionPatterns.entries){
    if(!entry.value.hasMatch(value))continue;
    if(found!=EpisodeEdition.unknown)return EpisodeEdition.unknown;
    found=entry.key;
  }
  return found;
}
