/// Validate configuration at the UI and network boundaries. Do not enable a
/// malformed proxy or send a partial repository URL while the user types.
abstract final class SettingsValidation {
  static String? repository(String input){
    final text=input.trim();
    final uri=Uri.tryParse(text);
    if(uri==null||!const {'https','http'}.contains(uri.scheme)||
        uri.host.isEmpty||uri.userInfo.isNotEmpty||uri.hasQuery||uri.hasFragment||
        RegExp(r'\s').hasMatch(text))return null;
    return text.replaceFirst(RegExp(r'/+$'),'');
  }
  static String? proxyAddress(String input){
    final text=input.trim();
    if(text.isEmpty||RegExp(r'\s|[/@?#;]').hasMatch(text))return null;
    final match=RegExp(r'^(?:\[[0-9a-fA-F:.]+\]|[A-Za-z0-9._-]+):([0-9]{1,5})$').firstMatch(text);
    final port=int.tryParse(match?.group(1)??'');
    final uri=Uri.tryParse('http://$text');
    if(uri==null||uri.host.isEmpty||uri.userInfo.isNotEmpty||
        port==null||port<1||port>65535)return null;
    return text;
  }
  static String proxyDirective(Object? type,Object? address){
    if(type is! String||!const {'PROXY','SOCKS4','SOCKS5'}.contains(type)||
        address is! String)return 'DIRECT';
    final valid=proxyAddress(address);
    return valid==null?'DIRECT':'$type $valid';
  }
}
