import 'package:supabase_flutter/supabase_flutter.dart';
import 'admin_api.dart';

/// No service-role key, custom claims or client-side admin permissions.
/// The database enforces both its own allowlist and AAL2 for every data RPC.
class SupabaseAdminApi implements AdminApi {
  final SupabaseClient client;
  SupabaseAdminApi(this.client);

  @override
  Stream<void> get revoked => client.auth.onAuthStateChange
      .where((event) => event.event == AuthChangeEvent.signedOut)
      .map<void>((_) {});

  Future<Object?> _rpc(String name, [Json? params]) async {
    if (client.auth.currentSession == null) throw const SessionExpired();
    try {
      return await client.rpc(name, params: params);
    } on PostgrestException catch (e) {
      if(e.code=='42501') throw const AccessDenied();
      if(e.code=='PGRST301' || e.code=='PGRST302' || e.code=='401') throw const SessionExpired();
      throw const AdminFailure('Не удалось получить данные. Повторите попытку.');
    } catch (_) {
      throw const AdminFailure('Не удалось получить данные. Проверьте соединение.');
    }
  }

  @override
  Future<List<MfaFactor>> signIn(String email, String password) async {
    try {
      final result = await client.auth.signInWithPassword(email:email,password:password);
      if(result.session==null || result.user?.emailConfirmedAt==null) {
        throw const AdminFailure('Подтвердите email и войдите снова.');
      }
      if (await _rpc('pingr_admin_can_enroll') != true) {
        throw const AccessDenied();
      }
      final list = await client.auth.mfa.listFactors();
      return List.unmodifiable(list.totp.map((factor)=>MfaFactor(
        factor.id, factor.friendlyName ?? 'Приложение-аутентификатор',
      )));
    } on AccessDenied {
      rethrow;
    } on SessionExpired {
      rethrow;
    } on AdminFailure {
      rethrow;
    } catch (_) {
      throw const AdminFailure('Не удалось войти. Проверьте email, пароль и подтверждение почты.');
    }
  }

  @override
  Future<MfaEnrollment> enrollTotp() async {
    if(await _rpc('pingr_admin_can_enroll') != true) throw const AccessDenied();
    try {
      final result=await client.auth.mfa.enroll(factorType:FactorType.totp);
      final secret=result.totp?.secret;
      if(secret==null || secret.isEmpty) {
        throw const AdminFailure('Не удалось настроить аутентификатор');
      }
      return MfaEnrollment(result.id,secret);
    } catch (_) {
      throw const AdminFailure('Не удалось настроить аутентификатор. Попробуйте снова.');
    }
  }

  @override
  Future<void> verifyTotp(String factorId,String code) async {
    if(await _rpc('pingr_admin_can_enroll') != true) throw const AccessDenied();
    try {
      final challenge=await client.auth.mfa.challenge(factorId:factorId);
      await client.auth.mfa.verify(factorId:factorId,challengeId:challenge.id,code:code);
    } catch (_) {
      throw const AdminFailure('Код не подтверждён. Получите актуальные шесть цифр и повторите.');
    }
  }

  @override
  Future<Overview> overview() async => Overview.fromJson(object(await _rpc('pingr_admin_dashboard')));

  Json _pageArgs(int offset) {
    if(offset<0 || offset>10000) throw const AdminFailure('Недопустимая страница');
    return {'p_limit':25,'p_offset':offset};
  }

  @override
  Future<ResultPage<AdminUser>> users(String search,int offset) async {
    if(search.length>64) throw const AdminFailure('Имя слишком длинное');
    return ResultPage.fromJson(object(await _rpc('pingr_admin_users',{
      ..._pageArgs(offset),'p_search':search,
    })),AdminUser.fromJson,offset);
  }

  @override
  Future<ResultPage<AdminPayment>> payments(int offset,{int? userId}) async =>
    ResultPage.fromJson(object(await _rpc('pingr_admin_payments',{
      ..._pageArgs(offset),'p_user_id':userId,
    })),AdminPayment.fromJson,offset);

  @override
  Future<ResultPage<LedgerRecord>> ledger(int offset,{int? userId}) async =>
    ResultPage.fromJson(object(await _rpc('pingr_admin_ledger',{
      ..._pageArgs(offset),'p_user_id':userId,
    })),LedgerRecord.fromJson,offset);

  @override
  Future<void> signOut() async {
    await client.auth.signOut(scope:SignOutScope.local);
  }
}
