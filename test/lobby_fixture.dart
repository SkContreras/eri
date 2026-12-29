import 'package:jiruhub/services/watch_party/lobby_socket.dart';
import 'package:jiruhub/services/watch_party/room_link.dart';
import 'package:jiruhub/services/watch_party/protocol.dart';
import 'package:jiruhub/services/watch_party/session.dart';

/// Isolated, ephemeral broadcast scoped to the handle used by a test.
class LobbyHub {
  final sockets = <LobbyEndpoint>[];
  final wire = <String>[];
  bool drop = false;
  Future<LobbySocket> connect(
    RoomLink link,
    LobbyReceiver receive,
    void Function() lost,
  ) async {
    final endpoint = LobbyEndpoint(this, link.code, receive, lost);
    sockets.add(endpoint);
    return endpoint;
  }
}

class LobbyEndpoint implements LobbySocket {
  LobbyEndpoint(this.hub, this.topic, this.receive, this.lost);
  final LobbyHub hub;
  final String topic;
  final LobbyReceiver receive;
  final void Function() lost;
  @override
  void send(String event, String peer, String box) {
    hub.wire.addAll([topic, event, peer, box]);
    if (hub.drop && event == 'reply') {
      hub.drop = false;
      return;
    }
    for (final other in hub.sockets.toList()) {
      if (other != this && topic == other.topic) {
        other.receive(event, peer, box);
      }
    }
  }

  @override
  void close() => hub.sockets.remove(this);
}

PartySession onlineFixture(LobbyHub hub) => PartySession(
  PartyPlayer(
    read: () => PartyFrame(partyDigest('example'), 3500, 200000, true, 1),
    select: (_) => true,
    seek: (_) async {},
    pause: () async {},
    play: () async {},
    rate: (_) async {},
  ),
  cloudRequest: (body) async => body['action'] == 'leave'
      ? {'status': 'end'}
      : {
          'status': 'ok',
          'n': 2,
          'topic': 'a' * 64,
          'age': 10,
          'frame': body['frame'],
        },
  cloudListen: (_, _) async {},
  lobbyConnect: hub.connect,
);
