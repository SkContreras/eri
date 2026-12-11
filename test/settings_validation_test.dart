import 'package:flutter_test/flutter_test.dart';
import 'package:jiruhub/utils/settings_validation.dart';

void main(){
  test('repository URL is normalized and rejects partial or unsafe input',(){
    expect(SettingsValidation.repository(' https://example.com/eri/ '),'https://example.com/eri');
    expect(SettingsValidation.repository('http://localhost:8080/repo'),'http://localhost:8080/repo');
    for(final raw in ['', 'https://','file:///tmp/repo','https://user:secret@example.com',
      'https://example.com/?token=secret','https://example.com/#fragment','https://exa mple.com']){
      expect(SettingsValidation.repository(raw),isNull,reason:raw);
    }
  });
  test('proxy address validates host and explicit port including port 80 and IPv6',(){
    for(final raw in ['localhost:80','127.0.0.1:1080','[::1]:8080','proxy.example:443']){
      expect(SettingsValidation.proxyAddress(raw),raw);
    }
    for(final raw in ['','localhost','localhost:0','localhost:65536','https://proxy.example:8080',
      'proxy.example:abc','user@proxy.example:1080','localhost:8080;DIRECT','[::1]']){
      expect(SettingsValidation.proxyAddress(raw),isNull,reason:raw);
    }
    expect(SettingsValidation.proxyDirective('DIRECT','localhost:80'),'DIRECT');
    expect(SettingsValidation.proxyDirective('SOCKS5','localhost:1080'),'SOCKS5 localhost:1080');
    expect(SettingsValidation.proxyDirective('PROXY','invalid'),'DIRECT');
  });
}
