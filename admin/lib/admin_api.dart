import 'dart:math';

/// Admin account operations are explicit RPCs, independently authorized by
/// the database. All payments remain read-only.
abstract interface class AdminApi {
  Future<List<MfaFactor>> signIn(String email, String password);
  Future<MfaEnrollment> enrollTotp();
  Future<void> verifyTotp(String factorId, String code);
  Future<Overview> overview();
  Future<ResultPage<AdminUser>> users(String search, int offset);
  Future<ResultPage<AdminPayment>> payments(int offset, {int? userId});
  Future<ResultPage<LedgerRecord>> ledger(int offset, {int? userId});
  Future<ResultPage<AdminAudit>> audit(int offset, {int? userId});
  Future<AdminActionResult> applyAction(AdminActionRequest request);
  Future<void> signOut();
  Stream<void> get revoked;
}

/// Optional browser session lifecycle. Restore always checks the server;
/// this interface never grants permissions on its own.
abstract interface class TabRestorableAdminApi {
  Future<Overview?> restoreTab();
  void rememberVerifiedTab();
  Duration? get tabRemaining;
  bool touchTab();
}

class AccessDenied implements Exception {
  const AccessDenied();
}
class SessionExpired implements Exception {
  const SessionExpired();
}
class AdminActionRejected implements Exception {
  final String message;
  const AdminActionRejected(this.message);
}
class AdminActionUncertain implements Exception {
  const AdminActionUncertain();
}
class AdminFailure implements Exception {
  final String message;
  const AdminFailure(this.message);
}
String safeMessage(Object error) => error is AdminFailure
    ? error.message
    : error is AdminActionRejected
        ? error.message
        : error is AdminActionUncertain
            ? 'Результат не подтверждён. Повторите тот же запрос — не создавайте новый.'
    : error is AccessDenied
        ? 'Нет доступа к панели. Обратитесь к владельцу Pingr.'
        : error is SessionExpired
            ? 'Сессия истекла. Войдите заново.'
            : 'Не удалось получить данные. Попробуйте ещё раз.';

class MfaFactor {
  final String id, name;
  const MfaFactor(this.id, this.name);
}
class MfaEnrollment {
  final String id, secret;
  const MfaEnrollment(this.id, this.secret);
}

typedef Json = Map<String, dynamic>;
Json object(Object? value) {
  if (value is! Map) throw const AdminFailure('Некорректный ответ сервера');
  return Map<String, dynamic>.from(value);
}
int whole(Object? value) {
  final n = value is int ? value : value is String ? int.tryParse(value) : null;
  if (n == null) throw const AdminFailure('Некорректный числовой ответ');
  return n;
}
num decimal(Object? value) {
  final n = value is num ? value : num.tryParse('$value');
  if (n == null || !n.isFinite) throw const AdminFailure('Некорректная сумма');
  return n;
}
String requiredText(Object? value) {
  if (value is! String || value.isEmpty) throw const AdminFailure('Некорректный ответ сервера');
  return value;
}
String? optionalText(Object? value) => value is String ? value : null;

class Overview {
  final int users, wallets, stars, coins, payments, confirmed, pending, review, ledgerEntries;
  final num confirmedRub;
  const Overview({
    required this.users, required this.wallets, required this.stars,
    required this.coins, required this.payments, required this.confirmed,
    required this.pending, required this.review, required this.confirmedRub,
    required this.ledgerEntries,
  });
  factory Overview.fromJson(Json j) => Overview(
    users: whole(j['users_total']), wallets: whole(j['wallets_total']),
    stars: whole(j['stars_total']), coins: whole(j['coins_total']),
    payments: whole(j['payments_total']), confirmed: whole(j['payments_confirmed']),
    pending: whole(j['payments_pending']), review: whole(j['payments_review']),
    confirmedRub: decimal(j['confirmed_amount_rub']), ledgerEntries: whole(j['ledger_entries_total']),
  );
}
class AdminUser {
  final int id;
  final int? stars, coins;
  final String username;
  final bool premium;
  final AdminBadge badge;
  final String? premiumUntil;
  const AdminUser(this.id, this.username, this.stars, this.coins, this.premium,
      {this.badge=AdminBadge.none,this.premiumUntil});
  factory AdminUser.fromJson(Json j) => AdminUser(
    whole(j['id']), requiredText(j['username']),
    j['stars']==null?null:whole(j['stars']), j['coins']==null?null:whole(j['coins']), j['premium'] == true,
    badge:AdminBadge.parse(j['badge']),premiumUntil:optionalText(j['premium_until']),
  );
}
class AdminPayment {
  final int id, userId, stars;
  final String username, provider, status;
  final num rub;
  final String? packId, createdAt, paidAt;
  const AdminPayment(this.id,this.userId,this.username,this.provider,this.status,
      this.stars,this.rub,this.packId,this.createdAt,this.paidAt);
  factory AdminPayment.fromJson(Json j) => AdminPayment(
    whole(j['id']), whole(j['user_id']), requiredText(j['username']),
    requiredText(j['provider']), requiredText(j['status']), whole(j['stars']),
    decimal(j['amount_rub']), optionalText(j['pack_id']),
    optionalText(j['created_at']), optionalText(j['paid_at']),
  );
}
class LedgerRecord {
  final int id, userId, delta;
  final String username, currency;
  final String? reason, reference, createdAt;
  const LedgerRecord(this.id,this.userId,this.username,this.currency,this.delta,
      this.reason,this.reference,this.createdAt);
  factory LedgerRecord.fromJson(Json j) => LedgerRecord(
    whole(j['id']),whole(j['user_id']),requiredText(j['username']),
    requiredText(j['currency']),whole(j['delta']),optionalText(j['reason']),
    optionalText(j['reference']),optionalText(j['created_at']),
  );
}
class ResultPage<T> {
  final List<T> items;
  final int? nextOffset;
  const ResultPage(this.items,this.nextOffset);
  factory ResultPage.fromJson(Json j,T Function(Json) parse,int offset) {
    final rows=j['items'];
    if (rows is! List || j['has_more'] is! bool) throw const AdminFailure('Некорректная страница');
    final n=j['has_more']==true ? whole(j['next_offset']) : null;
    if (n!=null && (n<=offset || n>10000)) throw const AdminFailure('Некорректная страница');
    return ResultPage(List.unmodifiable(rows.map((r)=>parse(object(r)))),n);
  }
}
String money(num n) => '${n.toStringAsFixed(2).replaceAll('.', ',')} ₽';
String paymentStatus(String value) => switch(value) {
  'succeeded' => 'Подтверждён',
  'pending' || 'waiting' || 'creating' => 'Ожидает',
  'review' => 'На проверке',
  'failed' => 'Ошибка',
  'canceled' || 'cancelled' || 'expired' => 'Отменён',
  'refunded' => 'Возврат',
  _ => 'Неизвестный статус',
};
String dateLabel(String? value) {
  if(value==null) return '—';
  final d=DateTime.tryParse(value)?.toLocal();
  if(d==null) return '—';
  String two(int v)=>v.toString().padLeft(2,'0');
  return '${two(d.day)}.${two(d.month)}.${d.year} ${two(d.hour)}:${two(d.minute)}';
}


enum AdminBadge {
  none('Без метки'), verified('Верифицирован'), scam('SCAM');
  final String label;
  const AdminBadge(this.label);
  static AdminBadge parse(Object? value) => switch(value) {
    'verified'=>verified,'scam'=>scam,_=>none,
  };
}

enum AdminAction {
  grantCubes('grant_cubes','Начислить кубки',10000),
  extendPremium('extend_premium','Продлить Premium',365),
  setBadge('set_badge','Изменить метку',null);
  final String wire,label;
  final int? max;
  const AdminAction(this.wire,this.label,this.max);
  static AdminAction parse(Object? value) {
    for(final a in values) {
      if(a.wire==value) return a;
    }
    throw const AdminFailure('Некорректный вид операции');
  }
}

String secureActionId() {
  final random=Random.secure();
  final b=List<int>.generate(16,(_)=>random.nextInt(256));
  b[6]=(b[6]&15)|64;
  b[8]=(b[8]&63)|128;
  final h=b.map((n)=>n.toRadixString(16).padLeft(2,'0')).join();
  return '${h.substring(0,8)}-${h.substring(8,12)}-${h.substring(12,16)}-${h.substring(16,20)}-${h.substring(20)}';
}

/// Immutable payload including idempotency key. A retry sends all six
/// original arguments with the same UUID, never a new grant.
class AdminActionRequest {
  final String id,reason;
  final int userId;
  final AdminAction action;
  final int? amount;
  final AdminBadge? badge;
  const AdminActionRequest._(this.id,this.userId,this.action,this.amount,this.badge,this.reason);
  factory AdminActionRequest.create({
    required int userId, required AdminAction action, required String reason,
    int? amount, AdminBadge? badge,
  }) {
    final trimmed=reason.trim();
    if(userId<=0) throw const AdminActionRejected('Некорректный получатель');
    if(trimmed.isEmpty || trimmed.runes.length>240 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(trimmed)) {
      throw const AdminActionRejected('Причина: от 1 до 240 символов, без управляющих символов.');
    }
    if(action==AdminAction.setBadge) {
      if(badge==null || amount!=null) throw const AdminActionRejected('Выберите метку.');
    } else {
      if(badge!=null || amount==null || amount<1 || amount>action.max!) {
        throw AdminActionRejected('Введите целое число от 1 до ${action.max}.');
      }
    }
    return AdminActionRequest._(secureActionId(),userId,action,amount,badge,trimmed);
  }
  Json get params=>{
    'p_action_id':id,'p_user_id':userId,'p_action':action.wire,
    'p_amount':amount,'p_badge':badge?.name,'p_reason':reason,
  };
  String get description=>switch(action) {
    AdminAction.grantCubes=>'+$amount покупных кубков',
    AdminAction.extendPremium=>'+$amount дней Premium',
    AdminAction.setBadge=>'Метка: ${badge!.label}',
  };
}

class AdminActionResult {
  final String id;
  final int userId;
  final AdminAction action;
  final bool replayed;
  final int? stars;
  final AdminBadge badge;
  final String? premiumUntil,createdAt;
  const AdminActionResult(this.id,this.userId,this.action,this.replayed,this.stars,
      this.premiumUntil,this.badge,this.createdAt);
  factory AdminActionResult.fromJson(Json json,AdminActionRequest request) {
    final id=requiredText(json['action_id']), userId=whole(json['user_id']);
    final action=AdminAction.parse(json['action']);
    if(id!=request.id || userId!=request.userId || action!=request.action ||
      json['replayed'] is! bool || !const ['none','verified','scam'].contains(json['badge'])) {
      throw const AdminActionUncertain();
    }
    final stars=json['stars']==null?null:whole(json['stars']);
    final premiumUntil=optionalText(json['premium_until']);
    final badge=AdminBadge.parse(json['badge']);
    if((action==AdminAction.grantCubes && stars==null) ||
        (action==AdminAction.extendPremium && DateTime.tryParse(premiumUntil??'')==null) ||
        (action==AdminAction.setBadge && badge!=request.badge)) {
      throw const AdminActionUncertain();
    }
    return AdminActionResult(id,userId,action,json['replayed'] as bool,
      stars,premiumUntil,badge,optionalText(json['created_at']));
  }
}

class AdminAudit {
  final String id,username,actorRef,reason;
  final int userId;
  final AdminAction action;
  final int? amount,stars;
  final AdminBadge? requestedBadge;
  final AdminBadge resultBadge;
  final String? premiumUntil,createdAt;
  const AdminAudit(this.id,this.userId,this.username,this.actorRef,this.action,this.amount,
      this.requestedBadge,this.reason,this.stars,this.premiumUntil,this.resultBadge,this.createdAt);
  factory AdminAudit.fromJson(Json j)=>AdminAudit(
    requiredText(j['action_id']),whole(j['user_id']),requiredText(j['username']),
    requiredText(j['actor_ref']),AdminAction.parse(j['action']),
    j['amount']==null?null:whole(j['amount']),
    j['badge']==null?null:AdminBadge.parse(j['badge']),requiredText(j['reason']),
    j['stars']==null?null:whole(j['stars']),optionalText(j['premium_until']),
    AdminBadge.parse(j['result_badge']),optionalText(j['created_at']),
  );
}
