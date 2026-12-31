import 'package:supabase_flutter/supabase_flutter.dart';
import 'admin_api.dart';
import 'tab_session.dart';

/// Only known, non-sensitive diagnosis codes are translated. Never display
/// AuthException.message, raw responses, JWTs, TOTP secrets or account data.
Exception mfaFailure(Object error, {required bool verifying}) {
  if (error is AdminFailure || error is AccessDenied || error is SessionExpired) {
    return error as Exception;
  }
  if(error is AuthSessionMissingException) return const SessionExpired();
  if(error is AuthException) {
    switch(error.code) {
      case 'mfa_totp_enroll_not_enabled':
        return const AdminFailure('Сервер Supabase не разрешает подключение TOTP. Владелец должен включить TOTP Enroll и Verify в Authentication → Multi-Factor (MFA). [MFA-ENROLL-DISABLED]');
      case 'mfa_totp_verify_not_enabled':
        return const AdminFailure('Сервер Supabase не разрешает проверку TOTP. Владелец должен включить TOTP Verify. [MFA-VERIFY-DISABLED]');
      case 'mfa_factor_name_conflict':
      case 'mfa_verified_factor_exists':
        return const AdminFailure('У аккаунта уже есть аутентификатор. Войдите заново и проверьте список факторов. [MFA-EXISTS]');
      case 'too_many_enrolled_mfa_factors':
        return const AdminFailure('Достигнут лимит аутентификаторов. Обратитесь к владельцу; существующие факторы не удалены. [MFA-LIMIT]');
      case 'mfa_factor_not_found':
        return const AdminFailure('Аутентификатор не найден. Войдите заново. [MFA-NOT-FOUND]');
      case 'mfa_challenge_expired':
      case 'mfa_verification_failed':
      case 'mfa_verification_rejected':
        return const AdminFailure('Код не подтверждён. Получите актуальные шесть цифр и повторите. [MFA-CODE]');
      case 'mfa_ip_address_mismatch':
        return const AdminFailure('Подключение и проверка должны выполняться через одну сеть. [MFA-NETWORK-CHANGED]');
      case 'session_not_found':
      case 'session_expired':
      case 'bad_jwt':
      case 'no_authorization':
      case 'insufficient_aal':
      case 'reauthentication_needed':
        return const SessionExpired();
      case 'over_request_rate_limit':
        return const AdminFailure('Слишком много попыток. Подождите и повторите. [MFA-RATE]');
    }
    final status=int.tryParse(error.statusCode??'');
    if(status==401 || status==403) return const SessionExpired();
    if(status==429) return const AdminFailure('Слишком много попыток. Подождите и повторите. [MFA-RATE]');
    if(status==null) return const AdminFailure('Не удалось связаться с Auth API. Проверьте соединение и повторите. [MFA-NET]');
    if(status>=500 && status<=599) return const AdminFailure('Сервис аутентификации временно недоступен. Повторите позже. [MFA-SERVER]');
    final label=verifying?'Не удалось подтвердить код.':'Не удалось настроить аутентификатор.';
    if(status>=400 && status<=499) return AdminFailure('$label Код ответа: $status. [MFA-HTTP]');
    return AdminFailure('$label [MFA-RESPONSE]');
  }
  if(error is ArgumentError) return const AdminFailure('Не удалось подготовить запрос настройки 2FA. [MFA-CLIENT]');
  return const AdminFailure('Некорректный ответ при подключении 2FA. Войдите заново перед следующей попыткой. [MFA-RESPONSE]');
}

/// Keep the pinned SDK call in one place so its HTTP contract can be tested
/// with a synthetic GoTrue transport. This does not grant admin permissions.
Future<AuthMFAEnrollResponse> enrollPingrTotp(GoTrueClient auth) =>
    auth.mfa.enroll(factorType:FactorType.totp,issuer:'Pingr Admin');

/// No service-role key, custom claims or client-side admin permissions.
/// The database enforces both its own allowlist and AAL2 for every data RPC.
class SupabaseAdminApi implements AdminApi,TabRestorableAdminApi {
  final SupabaseClient client;
  final TabSessionState? tabSession;
  bool _foreignSession=false;
  bool _ownAttempt=false;
  SupabaseAdminApi(this.client,{this.tabSession});

  @override
  Stream<void> get revoked => client.auth.onAuthStateChange
      .where((state) {
        // GoTrue 2.13.0 broadcasts state within the same browser origin.
        // Another tab's login/token cannot authorize or persist this tab.
        if(state.fromBroadcast) {
          final own=_ownAttempt || (tabSession?.isOpen??false);
          _foreignSession=true;_ownAttempt=false;
          tabSession?.clear();
          client.auth.stopAutoRefresh();
          return own;
        }
        if(state.event==AuthChangeEvent.signedOut) {
          _foreignSession=false;_ownAttempt=false;
          tabSession?.clear();
          client.auth.stopAutoRefresh();
          return true;
        }
        if(state.event==AuthChangeEvent.tokenRefreshed &&
            !_foreignSession && (tabSession?.isOpen??false)) {
          if(!tabSession!.rotate(state.session?.refreshToken)) {
            client.auth.stopAutoRefresh();
            return true;
          }
        }
        return false;
      })
      .map<void>((_) {});

  void _requireSession() {
    if(!_ownAttempt || _foreignSession || client.auth.currentSession==null ||
        (tabSession?.remaining!=null && tabSession!.remaining!<=Duration.zero)) {
      throw const SessionExpired();
    }
  }

  @override
  Duration? get tabRemaining=>tabSession?.remaining;

  @override
  bool touchTab()=>tabSession?.touch()??true;

  @override
  void rememberVerifiedTab() {
    _requireSession();
    if(tabSession==null) return;
    final token=client.auth.currentSession?.refreshToken;
    if(token==null || !tabSession!.open(token)) throw const SessionExpired();
    // Refresh on demand via the SDK's AuthHttpClient. No idle tab's token
    // refresh timer is started, and no broadcast can refresh this tab.
  }

  @override
  Future<Overview?> restoreTab() async {
    final prior=tabSession?.takeSaved();
    if(prior==null) return null;
    _foreignSession=false;_ownAttempt=true;
    try {
      // Always exchange the stored refresh token over Auth HTTPS before
      // any data is displayed. The server still enforces AAL2, live
      // session, confirmed email and the database-owned allowlist.
      final result=await client.auth.setSession(prior.refreshToken);
      if(result.session==null || result.user?.emailConfirmedAt==null) {
        throw const SessionExpired();
      }
      _requireSession();
      final data=await overview();
      _requireSession();
      final token=client.auth.currentSession?.refreshToken;
      if(token==null || !tabSession!.open(token,previous:prior)) {
        throw const SessionExpired();
      }
      return data;
    } on AccessDenied {
      rethrow;
    } on SessionExpired {
      rethrow;
    } catch(_) {
      throw const SessionExpired();
    }
  }

  Future<Object?> _rpc(String name, [Json? params]) async {
    _requireSession();
    try {
      final result=await client.rpc(name, params: params);
      _requireSession();
      return result;
    } on PostgrestException catch (e) {
      if(e.code=='42501') throw const AccessDenied();
      if(e.code=='PGRST301' || e.code=='PGRST302' || e.code=='401') throw const SessionExpired();
      throw const AdminFailure('Не удалось получить данные. Повторите попытку.');
    } on SessionExpired {
      rethrow;
    } on AuthSessionMissingException {
      throw const SessionExpired();
    } on AuthException catch(e) {
      if(const ['session_not_found','session_expired','refresh_token_not_found',
        'refresh_token_already_used','bad_jwt','no_authorization','insufficient_aal'].contains(e.code)
        || e.statusCode=='401' || e.statusCode=='403') throw const SessionExpired();
      throw const AdminFailure('Не удалось подтвердить сессию. Проверьте соединение.');
    } catch (_) {
      throw const AdminFailure('Не удалось получить данные. Проверьте соединение.');
    }
  }

  @override
  Future<List<MfaFactor>> signIn(String email, String password) async {
    tabSession?.clear();
    _foreignSession=false;_ownAttempt=true;
    try {
      final result = await client.auth.signInWithPassword(email:email,password:password);
      if(result.session==null || result.user?.emailConfirmedAt==null) {
        throw const AdminFailure('Подтвердите email и войдите снова.');
      }
      if (await _rpc('pingr_admin_can_enroll') != true) {
        throw const AccessDenied();
      }
      final list = await client.auth.mfa.listFactors();
      _requireSession();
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
      // gotrue 2.13.0 requires issuer for TOTP even though the
      // parameter is nullable. Without it the SDK throws before HTTP.
      final result=await enrollPingrTotp(client.auth);
      final secret=result.totp?.secret;
      if(secret==null || secret.isEmpty) {
        throw const AdminFailure('Сервер не вернул данные настройки. Войдите заново перед следующей попыткой. [MFA-RESPONSE]');
      }
      return MfaEnrollment(result.id,secret);
    } catch (error) {
      throw mfaFailure(error,verifying:false);
    }
  }

  @override
  Future<void> verifyTotp(String factorId,String code) async {
    if(await _rpc('pingr_admin_can_enroll') != true) throw const AccessDenied();
    try {
      final challenge=await client.auth.mfa.challenge(factorId:factorId);
      await client.auth.mfa.verify(factorId:factorId,challengeId:challenge.id,code:code);
    } catch (error) {
      throw mfaFailure(error,verifying:true);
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
  Future<ResultPage<AdminAudit>> audit(int offset,{int? userId}) async =>
    ResultPage.fromJson(object(await _rpc('pingr_admin_audit',{
      ..._pageArgs(offset),'p_user_id':userId,
    })),AdminAudit.fromJson,offset);

  @override
  Future<AdminActionResult> applyAction(AdminActionRequest request) async {
    _requireSession();
    try {
      final result=await client.rpc('pingr_admin_apply_action',params:request.params);
      _requireSession();
      return AdminActionResult.fromJson(object(result),request);
    } on PostgrestException catch(e) {
      if(e.code=='42501') throw const AccessDenied();
      if(e.code=='PGRST301' || e.code=='PGRST302' || e.code=='401') throw const SessionExpired();
      if(e.code=='22023') throw const AdminActionRejected('Сервер отклонил параметры. Проверьте сумму, метку и причину.');
      if(e.code=='23505') throw const AdminActionRejected('Конфликт идентификатора операции. Проверьте аудит до создания нового действия.');
      // Unknown HTTP/RPC outcomes are not assumed to be failures: the
      // transaction might already be committed. Keep the same request ID.
      throw const AdminActionUncertain();
    } on SessionExpired {
      rethrow;
    } catch(_) {
      throw const AdminActionUncertain();
    }
  }

  @override
  Future<void> signOut() async {
    // Clear the tab before any network call, even when offline.
    tabSession?.clear();
    client.auth.stopAutoRefresh();
    _ownAttempt=false;
    // The pinned SDK can replace its current session from another tab.
    // Never revoke that other tab's session while closing this interface.
    if(_foreignSession) return;
    await client.auth.signOut(scope:SignOutScope.local);
  }
}
