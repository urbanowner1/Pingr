import 'dart:convert';

/// Only a refresh token and two deadlines are stored. No account data,
/// password, TOTP secret, access token or cached dashboard is persisted.
abstract interface class TabStorage {
  String? read();
  void write(String value);
  void clear();
}

class TabSessionRecord {
  final String refreshToken;
  final int startedAt,activeAt;
  const TabSessionRecord(this.refreshToken,this.startedAt,this.activeAt);
}

class TabSessionState {
  static const idleLimit=Duration(minutes:15);
  static const absoluteLimit=Duration(hours:8);
  final TabStorage storage;
  final DateTime Function() _clock;
  TabSessionRecord? _record;
  TabSessionState(this.storage,{DateTime Function()? clock}):_clock=clock??DateTime.now;

  int get _now=>_clock().millisecondsSinceEpoch;
  bool get isOpen=>_record!=null;
  Duration? get remaining=>_record==null?null:_remaining(_record!);
  Duration _remaining(TabSessionRecord r) {
    final now=_now;
    // A changed clock or malformed timestamps must not extend the session.
    if(r.startedAt<=0 || r.activeAt<r.startedAt || r.activeAt>now) return Duration.zero;
    final idle=r.activeAt+idleLimit.inMilliseconds-now;
    final absolute=r.startedAt+absoluteLimit.inMilliseconds-now;
    final ms=idle<absolute?idle:absolute;
    return Duration(milliseconds:ms>0?ms:0);
  }
  static bool validToken(Object? t)=>t is String && t.isNotEmpty &&
      t.length<=8192 && !RegExp(r'[\x00-\x20\x7f]').hasMatch(t);

  /// Consume the previous record; restore cannot write it back until the
  /// fresh Auth refresh and the server's AAL2 dashboard gate succeed.
  TabSessionRecord? takeSaved() {
    _record=null;
    try {
      final raw=storage.read();
      storage.clear();
      if(raw==null || raw.length>10000) return null;
      final decoded=jsonDecode(raw);
      if(decoded is! Map || decoded.length!=3 ||
          !validToken(decoded['refresh']) ||
          decoded['started'] is! int || decoded['active'] is! int) return null;
      final r=TabSessionRecord(decoded['refresh'] as String,
          decoded['started'] as int,decoded['active'] as int);
      return _remaining(r)>Duration.zero?r:null;
    } catch(_) {
      // Storage disabled/invalid: fall back to a fresh password + MFA login.
      return null;
    }
  }

  /// Called exclusively after an authorized server response.
  bool open(String token,{TabSessionRecord? previous}) {
    if(!validToken(token) || (previous!=null && _remaining(previous)<=Duration.zero)) {
      clear();return false;
    }
    final now=_now;
    _record=TabSessionRecord(token,previous?.startedAt??now,previous?.activeAt??now);
    _persist();
    return true;
  }
  bool touch() {
    final r=_record;
    if(r==null || _remaining(r)<=Duration.zero) return false;
    _record=TabSessionRecord(r.refreshToken,r.startedAt,_now);
    _persist();
    return true;
  }
  bool rotate(String? token) {
    final r=_record;
    if(r==null || _remaining(r)<=Duration.zero || !validToken(token)) return false;
    if(token!=r.refreshToken) {
      _record=TabSessionRecord(token!,r.startedAt,r.activeAt);
      _persist();
    }
    return true;
  }
  void _persist() {
    final r=_record;
    if(r==null) return;
    try {
      storage.write(jsonEncode({'refresh':r.refreshToken,'started':r.startedAt,'active':r.activeAt}));
    } catch(_) {
      // A browser that disallows storage can still use an in-memory session.
      try {storage.clear();} catch(_) {}
    }
  }
  void clear() {
    _record=null;
    try {storage.clear();} catch(_) {}
  }
}
