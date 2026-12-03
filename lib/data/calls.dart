import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'cloud_store.dart';
import 'session.dart';

class CallController extends ChangeNotifier {
  final Session session;
  final Future<MediaStream> Function(Map<String, dynamic>) _openMicrophone;
  final Future<RTCPeerConnection> Function(Map<String, dynamic>) _openPeer;
  final Duration mediaTimeout;
  int _attempt = 0;
  CallController(
    this.session, {
    Future<MediaStream> Function(Map<String, dynamic>)? openMicrophone,
    Future<RTCPeerConnection> Function(Map<String, dynamic>)? openPeer,
    this.mediaTimeout = const Duration(seconds: 15),
  }) : _openMicrophone = openMicrophone ?? navigator.mediaDevices.getUserMedia,
       _openPeer =
           openPeer ?? ((configuration) => createPeerConnection(configuration));
  RTCPeerConnection? _peer;
  MediaStream? _local;
  int? id, chat, caller, callee;
  String state = 'idle', error = '';
  bool _disposed = false;
  bool muted = false,
      speaker = false,
      busy = false,
      _remoteSet = false,
      _polling = false;
  DateTime? connectedAt, _started;
  Timer? _timer;
  final _seen = <int>{};
  Map<String, dynamic>? incoming;
  bool get active => state != 'idle';
  bool get ringing => state == 'ringing';
  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> init() async {
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => poll());
  }

  CloudStore get _store {
    final s = session.store;
    if (s is! CloudStore || session.active == null)
      throw const FormatException('Звонки доступны в облачных профилях');
    return s;
  }

  Future<String> _description(String type, int attempt) async {
    _check(attempt);
    final peer = _peer!;
    final complete = Completer<void>();
    peer.onIceGatheringState = (state) {
      if (state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !complete.isCompleted) {
        complete.complete();
      }
    };
    final description = type == 'offer'
        ? await peer.createOffer()
        : await peer.createAnswer();
    _check(attempt);
    await peer.setLocalDescription(description);
    _check(attempt);
    if (peer.iceGatheringState !=
        RTCIceGatheringState.RTCIceGatheringStateComplete) {
      await complete.future.timeout(
        const Duration(seconds: 15),
        onTimeout: () {},
      );
    }
    _check(attempt);
    final local = await peer.getLocalDescription();
    _check(attempt);
    if (local?.sdp == null)
      throw const FormatException('Не удалось подготовить аудиосоединение');
    return local!.sdp!;
  }

  void _check(int attempt) {
    if (_disposed || attempt != _attempt) throw const _CallCancelled();
  }

  // A timed-out/cancelled native request may still complete later. Dispose its
  // result instead of attaching it to a new call or keeping the microphone on.
  Future<T> _resource<T>(
    Future<T> request,
    int attempt,
    Future<void> Function(T) release,
    String timeoutMessage,
  ) {
    var expired = false;
    return request
        .then((value) async {
          if (expired || _disposed || attempt != _attempt) {
            await release(value);
            throw const _CallCancelled();
          }
          return value;
        })
        .timeout(
          mediaTimeout,
          onTimeout: () {
            expired = true;
            throw FormatException(timeoutMessage);
          },
        );
  }

  static Future<void> _releaseStream(MediaStream stream) async {
    for (final track in stream.getTracks()) {
      try {
        await track.stop().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    try {
      await stream.dispose().timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  Future<void> _prepare(int attempt) async {
    _local = await _resource<MediaStream>(
      _openMicrophone({
        'audio': {
          'echoCancellation': true,
          'noiseSuppression': true,
          'autoGainControl': true,
        },
        'video': false,
      }),
      attempt,
      _releaseStream,
      'Микрофон не ответил. Проверьте доступ Ryadom к микрофону в настройках системы и повторите звонок.',
    );
    _check(attempt);
    final ice = <Map<String, dynamic>>[
      {'urls': 'stun:stun.l.google.com:19302'},
    ];
    final turn = session.option('turnUrl', '');
    if (turn.isNotEmpty) {
      final vault = session.credentialVault;
      if (vault != null) {
        final user = await vault.read(session.secretKey('turn.user')) ?? '',
            pass = await vault.read(session.secretKey('turn.password')) ?? '';
        ice.add({'urls': turn, 'username': user, 'credential': pass});
      }
    }
    _check(attempt);
    _peer = await _resource<RTCPeerConnection>(
      _openPeer({'iceServers': ice, 'sdpSemantics': 'unified-plan'}),
      attempt,
      (peer) async {
        try {
          await peer.close().timeout(const Duration(seconds: 2));
        } catch (_) {}
      },
      'Не удалось подготовить аудиосоединение. Повторите звонок.',
    );
    _check(attempt);
    _peer!.onConnectionState = (s) {
      if (_disposed || attempt != _attempt) return;
      if (s == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        state = 'connected';
        connectedAt ??= DateTime.now();
        _changed();
      }
      if (s == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        error =
            'Соединение не установлено. Для этой сети может понадобиться TURN-сервер.';
        unawaited(end());
      }
    };
    for (final track in _local!.getAudioTracks()) {
      _check(attempt);
      track.enabled = !muted;
      await _peer!.addTrack(track, _local!).timeout(mediaTimeout);
    }
    _check(attempt);
  }

  Future<void> start(int chatId) async {
    if (active || busy) throw const FormatException('Завершите текущий звонок');
    final attempt = ++_attempt;
    busy = true;
    error = '';
    chat = chatId;
    _started = DateTime.now();
    _changed();
    try {
      final store = _store;
      final owner = session.active!.id;
      await store.featureRpc('calls');
      _check(attempt);
      if (session.active?.id != owner || !identical(session.store, store))
        throw const FormatException('Профиль сменён');
      state = 'preparing';
      _changed();
      await _prepare(attempt);
      _check(attempt);
      final offer = await _description(
        'offer',
        attempt,
      ).timeout(const Duration(seconds: 25));
      _check(attempt);
      if (session.active?.id != owner || !identical(session.store, store))
        throw const FormatException('Профиль сменён');
      final created =
          await store.featureRpc('call_start', {
                'p_chat': chatId,
                'p_offer': offer,
              })
              as int;
      if (attempt != _attempt || _disposed) {
        await store.featureRpc('call_action', {
          'p_id': created,
          'p_action': 'end',
        });
        return;
      }
      id = created;
      caller = session.active!.id;
      state = 'calling';
    } catch (e) {
      if (attempt != _attempt || _disposed || e is _CallCancelled) return;
      error = '';
      await _cleanup();
      rethrow;
    } finally {
      if (attempt == _attempt) busy = false;
      _changed();
    }
  }

  Future<void> accept() async {
    if (incoming == null || busy) return;
    final attempt = ++_attempt;
    busy = true;
    error = '';
    state = 'connecting';
    _started = DateTime.now();
    _changed();
    try {
      final value = incoming!, store = _store;
      await _prepare(attempt);
      _check(attempt);
      await _peer!
          .setRemoteDescription(
            RTCSessionDescription(value['offer'] as String, 'offer'),
          )
          .timeout(mediaTimeout);
      _check(attempt);
      _remoteSet = true;
      final answer = await _description(
        'answer',
        attempt,
      ).timeout(const Duration(seconds: 25));
      _check(attempt);
      await store.featureRpc('call_action', {
        'p_id': id,
        'p_action': 'accept',
        'p_sdp': answer,
      });
    } catch (e) {
      if (attempt != _attempt || _disposed || e is _CallCancelled) return;
      error = e.toString();
      await end();
      rethrow;
    } finally {
      if (attempt == _attempt) busy = false;
      _changed();
    }
  }

  Future<void> poll() async {
    if (_polling ||
        (busy && id == null) ||
        session.active == null ||
        session.store is! CloudStore)
      return;
    _polling = true;
    final attempt = _attempt, store = _store;
    try {
      final rows = (await store.featureRpc('calls') as List).cast<Map>();
      if (_disposed || attempt != _attempt || !identical(store, session.store))
        return;
      if (busy && id == null) return;
      if (!active) {
        final next = rows
            .where(
              (r) =>
                  r['callee'] == session.active!.id &&
                  r['status'] == 'ringing' &&
                  !_seen.contains(r['id']),
            )
            .firstOrNull;
        if (next != null) {
          incoming = Map<String, dynamic>.from(next);
          id = next['id'] as int;
          chat = next['chat_id'] as int;
          caller = next['caller'] as int;
          callee = next['callee'] as int;
          state = 'ringing';
          _started = DateTime.now();
          _changed();
        }
        return;
      }
      if (id == null) return;
      final row = rows.where((r) => r['id'] == id).firstOrNull;
      if (row == null ||
          row['status'] == 'ended' ||
          row['status'] == 'declined') {
        if (row?['status'] == 'declined') error = 'Вызов отклонён';
        await _cleanup();
        _changed();
        return;
      }
      if (state == 'ringing' && row['status'] == 'accepted') {
        await _cleanup();
        _changed();
        return;
      }
      if (row['status'] == 'accepted' &&
          !_remoteSet &&
          row['answer'] != null &&
          _peer != null) {
        await _peer!
            .setRemoteDescription(
              RTCSessionDescription(row['answer'] as String, 'answer'),
            )
            .timeout(mediaTimeout);
        if (_disposed || attempt != _attempt) return;
        _remoteSet = true;
        state = 'connecting';
        _changed();
      }
      if (row['status'] == 'accepted')
        await _store.featureRpc('call_action', {
          'p_id': id,
          'p_action': 'touch',
        });
      if (state != 'connected' &&
          _started != null &&
          DateTime.now().difference(_started!).inSeconds > 75) {
        error = 'Время ожидания звонка истекло';
        await end();
      }
      if (state == 'connected') _changed();
    } catch (e) {
      if (attempt != _attempt || _disposed) return;
      if (active &&
          _started != null &&
          DateTime.now().difference(_started!).inSeconds > 90) {
        error = 'Связь с сервером потеряна';
        await _cleanup();
        _changed();
      }
    } finally {
      _polling = false;
    }
  }

  Future<void> end({bool decline = false}) async {
    final call = id;
    final store = session.store;
    // Invalidate pending microphone requests and close the UI immediately,
    // even if the signaling server is temporarily unreachable.
    await _cleanup();
    _changed();
    try {
      if (call != null && store is CloudStore) {
        await store
            .featureRpc('call_action', {
              'p_id': call,
              'p_action': decline ? 'decline' : 'end',
            })
            .timeout(const Duration(seconds: 5));
      }
    } catch (_) {}
  }

  Future<void> _cleanup() async {
    ++_attempt;
    if (id != null) _seen.add(id!);
    final local = _local, peer = _peer;
    _peer = null;
    _local = null;
    incoming = null;
    id = null;
    chat = null;
    caller = null;
    callee = null;
    state = 'idle';
    busy = false;
    muted = false;
    speaker = false;
    _remoteSet = false;
    connectedAt = null;
    _changed();
    if (local != null) await _releaseStream(local);
    try {
      await peer?.close().timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  void clearError() {
    error = '';
    _changed();
  }

  void toggleMute() {
    muted = !muted;
    for (final t in _local?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      t.enabled = !muted;
    }
    _changed();
  }

  Future<void> toggleSpeaker() async {
    if (!Platform.isAndroid) return;
    await Helper.setSpeakerphoneOn(!speaker);
    speaker = !speaker;
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    unawaited(_cleanup());
    super.dispose();
  }
}

class _CallCancelled implements Exception {
  const _CallCancelled();
}
