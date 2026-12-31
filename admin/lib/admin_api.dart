/// Only four read-only admin data calls. Authentication is a separate step.
/// Production implements the data calls with server-enforced RPC permissions.
abstract interface class AdminApi {
  Future<List<MfaFactor>> signIn(String email, String password);
  Future<MfaEnrollment> enrollTotp();
  Future<void> verifyTotp(String factorId, String code);
  Future<Overview> overview();
  Future<ResultPage<AdminUser>> users(String search, int offset);
  Future<ResultPage<AdminPayment>> payments(int offset, {int? userId});
  Future<ResultPage<LedgerRecord>> ledger(int offset, {int? userId});
  Future<void> signOut();
  Stream<void> get revoked;
}

class AccessDenied implements Exception {
  const AccessDenied();
}
class SessionExpired implements Exception {
  const SessionExpired();
}
class AdminFailure implements Exception {
  final String message;
  const AdminFailure(this.message);
}
String safeMessage(Object error) => error is AdminFailure
    ? error.message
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
  const AdminUser(this.id, this.username, this.stars, this.coins, this.premium);
  factory AdminUser.fromJson(Json j) => AdminUser(
    whole(j['id']), requiredText(j['username']),
    j['stars']==null?null:whole(j['stars']), j['coins']==null?null:whole(j['coins']), j['premium'] == true,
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
