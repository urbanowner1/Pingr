import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'cloud_store.dart';
import 'session.dart';

class CallController extends ChangeNotifier {
  final Session session;
  CallController(this.session);
  RTCPeerConnection? _peer;
  MediaStream? _local;
  RTCVideoRenderer? _audio;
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

  Future<String> _description(String type) async {
    final complete = Completer<void>();
    _peer!.onIceGatheringState = (state) {
      if (state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !complete.isCompleted)
        complete.complete();
    };
    final d = type == 'offer'
        ? await _peer!.createOffer()
        : await _peer!.createAnswer();
    await _peer!.setLocalDescription(d);
    if (_peer!.iceGatheringState !=
        RTCIceGatheringState.RTCIceGatheringStateComplete) {
      await complete.future.timeout(
        const Duration(seconds: 15),
        onTimeout: () {},
      );
    }
    return (await _peer!.getLocalDescription())!.sdp!;
  }

  Future<void> _prepare() async {
    _audio = RTCVideoRenderer();
    await _audio!.initialize();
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
    _peer = await createPeerConnection({
      'iceServers': ice,
      'sdpSemantics': 'unified-plan',
    });
    _peer!.onTrack = (e) {
      if (e.streams.isNotEmpty) _audio?.srcObject = e.streams.first;
    };
    _peer!.onConnectionState = (s) {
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
    _local = await navigator.mediaDevices.getUserMedia({
      'audio': {
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
      },
      'video': false,
    });
    for (final track in _local!.getAudioTracks()) {
      track.enabled = !muted;
      await _peer!.addTrack(track, _local!);
    }
  }

  Future<void> start(int chatId) async {
    if (active || busy) throw const FormatException('Завершите текущий звонок');
    busy = true;
    error = '';
    state = 'preparing';
    chat = chatId;
    _started = DateTime.now();
    _changed();
    try {
      final store = _store;
      final owner = session.active!.id;
      await _prepare();
      final offer = await _description('offer');
      if (session.active?.id != owner || !identical(session.store, store))
        throw const FormatException('Профиль сменён');
      id =
          await store.featureRpc('call_start', {
                'p_chat': chatId,
                'p_offer': offer,
              })
              as int;
      caller = session.active!.id;
      state = 'calling';
    } catch (e) {
      error = e.toString();
      await _cleanup();
      rethrow;
    } finally {
      busy = false;
      _changed();
    }
  }

  Future<void> accept() async {
    if (incoming == null || busy) return;
    busy = true;
    error = '';
    state = 'connecting';
    _started = DateTime.now();
    _changed();
    try {
      final value = incoming!, store = _store;
      await _prepare();
      await _peer!.setRemoteDescription(
        RTCSessionDescription(value['offer'] as String, 'offer'),
      );
      _remoteSet = true;
      final answer = await _description('answer');
      await store.featureRpc('call_action', {
        'p_id': id,
        'p_action': 'accept',
        'p_sdp': answer,
      });
    } catch (e) {
      error = e.toString();
      await end();
      rethrow;
    } finally {
      busy = false;
      _changed();
    }
  }

  Future<void> poll() async {
    if (_polling || session.active == null || session.store is! CloudStore)
      return;
    _polling = true;
    try {
      final rows = (await _store.featureRpc('calls') as List).cast<Map>();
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
        await _peer!.setRemoteDescription(
          RTCSessionDescription(row['answer'] as String, 'answer'),
        );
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
    try {
      if (call != null && session.store is CloudStore)
        await _store
            .featureRpc('call_action', {
              'p_id': call,
              'p_action': decline ? 'decline' : 'end',
            })
            .timeout(const Duration(seconds: 5));
    } catch (_) {
    } finally {
      await _cleanup();
      _changed();
    }
  }

  Future<void> _cleanup() async {
    if (id != null) _seen.add(id!);
    for (final t in _local?.getTracks() ?? <MediaStreamTrack>[]) {
      t.stop();
    }
    await _local?.dispose();
    await _peer?.close();
    if (_audio != null) {
      _audio!.srcObject = null;
      await _audio!.dispose();
    }
    _peer = null;
    _local = null;
    _audio = null;
    incoming = null;
    id = null;
    chat = null;
    caller = null;
    callee = null;
    state = 'idle';
    muted = false;
    speaker = false;
    _remoteSet = false;
    connectedAt = null;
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
