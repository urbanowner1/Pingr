import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr_admin/admin_app.dart';
import 'package:pingr_admin/admin_api.dart';
import 'package:pingr_admin/tab_session.dart';
import 'tab_session_test.dart' show MemoryTabStorage;

const overview=Overview(users:2,wallets:1,stars:1,coins:17,payments:3,confirmed:1,
  pending:2,review:0,confirmedRub:1,ledgerEntries:1);

class FakeApi implements AdminApi {
  bool approved=true, enrolled=true, verified=false, allowData=true;
  int gateCalls=0, loginCalls=0, signouts=0, userRequests=0;
  String? search;
  int? offset,userFilter;
  int walletStars=1;
  AdminBadge badge=AdminBadge.none;
  bool denyMutation=false,uncertainAfterCommit=false;
  final attempts=<AdminActionRequest>[];
  final receipts=<String,AdminActionResult>{};
  @override
  Stream<void> get revoked=>const Stream.empty();
  @override
  Future<List<MfaFactor>> signIn(String email,String password) async {
    loginCalls++;
    expect(email,'admin@example.test');
    expect(password,'test-only-password');
    if(!approved) throw const AccessDenied();
    return enrolled ? [const MfaFactor('factor','Authenticator')] : [];
  }
  @override
  Future<MfaEnrollment> enrollTotp() async=>const MfaEnrollment('new-factor','TESTONLYSECRET');
  @override
  Future<void> verifyTotp(String factorId,String code) async {
    if(code!='123456') throw const AdminFailure('Код не подтверждён');
    verified=true;
  }
  @override
  Future<Overview> overview() async{
    gateCalls++;
    if(!verified || !allowData) throw const AccessDenied();
    return overviewData;
  }
  Overview get overviewData=>const Overview(users:2,wallets:1,stars:1,coins:17,payments:3,
    confirmed:1,pending:2,review:0,confirmedRub:1,ledgerEntries:1);
  @override
  Future<ResultPage<AdminUser>> users(String q,int o) async{
    if(!verified || !allowData) throw const AccessDenied();
    userRequests++;search=q;offset=o;
    return o==0 ? ResultPage([AdminUser(1,'alice',walletStars,17,false,badge:badge)],25)
        : const ResultPage([AdminUser(2,'alex',null,null,false)],null);
  }
  @override
  Future<ResultPage<AdminPayment>> payments(int offset,{int? userId}) async{
    if(!verified || !allowData) throw const AccessDenied();
    userFilter=userId;
    return const ResultPage([AdminPayment(6,1,'alice','platega','succeeded',1,1,null,null,null)],null);
  }
  @override
  Future<ResultPage<LedgerRecord>> ledger(int offset,{int? userId}) async{
    if(!verified || !allowData) throw const AccessDenied();
    userFilter=userId;
    return const ResultPage([LedgerRecord(1,1,'alice','stars',1,'payment','pay:6',null)],null);
  }
  @override
  Future<ResultPage<AdminAudit>> audit(int offset,{int? userId}) async{
    if(!verified || !allowData) throw const AccessDenied();
    return ResultPage([
      for(final r in receipts.values)
        AdminAudit(r.id,r.userId,'alice','synthetic-admin',r.action,
          attempts.firstWhere((a)=>a.id==r.id).amount,
          attempts.firstWhere((a)=>a.id==r.id).badge,
          attempts.firstWhere((a)=>a.id==r.id).reason,r.stars,r.premiumUntil,r.badge,r.createdAt),
    ],null);
  }
  @override
  Future<AdminActionResult> applyAction(AdminActionRequest req) async{
    if(!verified || !allowData || denyMutation) throw const AccessDenied();
    attempts.add(req);
    final old=receipts[req.id];
    if(old!=null)return AdminActionResult(old.id,old.userId,old.action,true,
        old.stars,old.premiumUntil,old.badge,old.createdAt);
    if(req.action==AdminAction.grantCubes)walletStars+=req.amount!;
    if(req.action==AdminAction.setBadge)badge=req.badge!;
    final result=AdminActionResult(req.id,req.userId,req.action,false,walletStars,
        req.action==AdminAction.extendPremium?'2027-01-05T00:00:00Z':null,badge,'2026-12-31T12:00:00Z');
    receipts[req.id]=result;
    if(uncertainAfterCommit){
      uncertainAfterCommit=false;
      throw const AdminActionUncertain();
    }
    return result;
  }
  @override
  Future<void> signOut() async{signouts++;verified=false;}
}
class FakeTabApi extends FakeApi implements TabRestorableAdminApi {
  final TabSessionState tab;
  Completer<void>? gateDelay;
  bool expiredOnServer=false;
  int restoreCalls=0;
  FakeTabApi(this.tab);
  @override Duration? get tabRemaining=>tab.remaining;
  @override bool touchTab()=>tab.touch();
  @override void rememberVerifiedTab(){
    expect(verified,isTrue);
    expect(gateCalls,greaterThan(0));
    expect(tab.open('synthetic-fresh-token'),isTrue);
  }
  @override Future<Overview?> restoreTab() async {
    final prior=tab.takeSaved();
    if(prior==null) return null;
    restoreCalls++;
    final delay=gateDelay;
    if(delay!=null) await delay.future;
    if(expiredOnServer) throw const SessionExpired();
    verified=true;
    final data=await super.overview();
    if(!tab.open('synthetic-rotated-token',previous:prior)) throw const SessionExpired();
    return data;
  }
  @override Future<void> signOut() async {tab.clear();await super.signOut();}
}
Future<void> tapText(WidgetTester t,String label) async {
  final finder=find.text(label);
  await t.ensureVisible(finder);
  await t.tap(finder);
  await t.pumpAndSettle();
}
Future<void> login(WidgetTester t,FakeApi api) async {
  await t.pumpWidget(AdminApp(api:api));
  await t.enterText(find.byKey(const Key('admin-email')),'admin@example.test');
  await t.enterText(find.byKey(const Key('admin-password')),'test-only-password');
  await tapText(t,'Войти');
}
Future<void> verify(WidgetTester t,String code) async{
  await t.enterText(find.byKey(const Key('admin-totp')),code);
  await tapText(t,'Подтвердить');
}
void main(){
  testWidgets('Unapproved account never sees MFA enrollment or private data',(t) async{
    final api=FakeApi()..approved=false;
    await login(t,api);
    expect(find.text('Доступ запрещён'),findsOneWidget);
    expect(find.text('Настроить 2FA'),findsNothing);
    expect(api.gateCalls,0);
    expect(api.signouts,1);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('MFA and server permission both required; search, page, and user payment filter',(t) async{
    t.view.physicalSize=const Size(1200,900);
    t.view.devicePixelRatio=1;
    addTearDown(()=>t.view.resetPhysicalSize());
    addTearDown(()=>t.view.resetDevicePixelRatio());
    final api=FakeApi();
    await login(t,api);
    expect(find.text('Двухфакторная аутентификация'),findsOneWidget);
    expect(api.gateCalls,0);
    await verify(t,'000000');
    expect(find.text('Код не подтверждён'),findsOneWidget);
    expect(api.gateCalls,0);
    await verify(t,'123456');
    expect(api.gateCalls,1);
    expect(find.text('Сводка с сервера Pingr'),findsOneWidget);
    final users=find.descendant(of:find.byType(NavigationRail),matching:find.text('Пользователи'));
    await t.tap(users);await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('user-search')),'ali');
    await tapText(t,'Найти');
    expect(api.search,'ali');
    expect(find.text('@alice'),findsOneWidget);
    await tapText(t,'Далее');
    expect(api.offset,25);
    expect(find.text('Покупные кубки: —'),findsOneWidget);
    await tapText(t,'Назад');
    final p=find.descendant(of:find.byType(OutlinedButton),matching:find.text('Платежи'));
    await t.tap(p);await t.pumpAndSettle();
    expect(api.userFilter,1);
    expect(find.text('Заказ №6'),findsOneWidget);
    api.allowData=false;
    await t.tap(find.byTooltip('Обновить'));await t.pumpAndSettle();
    expect(find.text('Доступ запрещён'),findsOneWidget);
    expect(find.text('Заказ №6'),findsNothing);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('First enrollment secret disappears once verified and signout clears screen',(t) async{
    final api=FakeApi()..enrolled=false;
    await login(t,api);
    await tapText(t,'Настроить 2FA');
    expect(find.text('TESTONLYSECRET'),findsOneWidget);
    expect(api.gateCalls,0);
    await verify(t,'123456');
    expect(find.text('TESTONLYSECRET'),findsNothing);
    await t.tap(find.byTooltip('Выйти'));await t.pumpAndSettle();
    expect(find.byKey(const Key('admin-email')),findsOneWidget);
    expect(find.text('Сводка с сервера Pingr'),findsNothing);
    expect(api.signouts,1);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Admin action validates, cancels, retries the SAME UUID and refreshes only server result',(t) async{
    t.view.physicalSize=const Size(1200,900);
    t.view.devicePixelRatio=1;
    addTearDown(()=>t.view.resetPhysicalSize());
    addTearDown(()=>t.view.resetDevicePixelRatio());
    final api=FakeApi();
    await login(t,api);
    await verify(t,'123456');
    await t.tap(find.descendant(of:find.byType(NavigationRail),matching:find.text('Пользователи')));
    await t.pumpAndSettle();
    final manage=find.byKey(const ValueKey('manage-user-1'));
    await t.ensureVisible(manage);
    await t.tap(manage);await t.pumpAndSettle();
    await tapText(t,'Проверить и подтвердить');
    expect(api.attempts,isEmpty);
    expect(find.textContaining('Причина: от 1'),findsOneWidget);
    await t.enterText(find.byKey(const Key('admin-action-amount')),'0');
    await t.enterText(find.byKey(const Key('admin-action-reason')),'Внутренний тест');
    await tapText(t,'Проверить и подтвердить');
    expect(find.textContaining('Введите целое число от 1 до 10000'),findsOneWidget);
    expect(api.attempts,isEmpty);
    await t.enterText(find.byKey(const Key('admin-action-amount')),'15');
    await tapText(t,'Проверить и подтвердить');
    expect(find.text('Получатель: @alice · ID 1'),findsOneWidget);
    await tapText(t,'Отмена');
    expect(api.attempts,isEmpty);
    await tapText(t,'Проверить и подтвердить');
    api.uncertainAfterCommit=true;
    await tapText(t,'Применить');
    expect(api.attempts.length,1);
    expect(api.walletStars,16);
    final first=api.attempts.single;
    expect(find.textContaining('Результат не подтверждён'),findsOneWidget);
    await tapText(t,'Закрыть');
    expect(find.textContaining('Есть неподтверждённое действие'),findsOneWidget);
    await t.ensureVisible(manage);
    await t.tap(manage);await t.pumpAndSettle();
    await tapText(t,'Повторить тот же запрос');
    expect(api.attempts.length,2);
    expect(api.attempts.last.id,first.id);
    expect(api.attempts.last.params,first.params);
    expect(api.walletStars,16);
    expect(find.text('Уже выполнено. Повторно не начислено.'),findsOneWidget);
    await tapText(t,'Закрыть');
    expect(find.text('Покупные кубки: 16'),findsOneWidget);
    expect(api.userRequests,greaterThan(1));
    await t.tap(find.descendant(of:find.byType(NavigationRail),matching:find.text('Аудит')));
    await t.pumpAndSettle();
    expect(find.text('Причина: Внутренний тест'),findsOneWidget);
    expect(find.text('Операция: ${first.id}'),findsOneWidget);
    await t.tap(find.descendant(of:find.byType(NavigationRail),matching:find.text('Пользователи')));
    await t.pumpAndSettle();
    await t.tap(manage);await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('admin-action-kind')));await t.pumpAndSettle();
    await t.tap(find.text('Продлить Premium').last);await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('admin-action-amount')),'7');
    await t.enterText(find.byKey(const Key('admin-action-reason')),'Тест Premium');
    await tapText(t,'Проверить и подтвердить');
    expect(find.text('+7 дней Premium'),findsOneWidget);
    await tapText(t,'Применить');
    expect(api.attempts.last.action,AdminAction.extendPremium);
    expect(api.attempts.last.amount,7);
    expect(api.walletStars,16);
    await tapText(t,'Закрыть');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Verified/SCAM is explicit and server permission denial closes the user dialog',(t) async {
    t.view.physicalSize=const Size(1200,900);
    t.view.devicePixelRatio=1;
    addTearDown(()=>t.view.resetPhysicalSize());
    addTearDown(()=>t.view.resetDevicePixelRatio());
    final api=FakeApi()..badge=AdminBadge.verified;
    await login(t,api);await verify(t,'123456');
    await t.tap(find.descendant(of:find.byType(NavigationRail),matching:find.text('Пользователи')));
    await t.pumpAndSettle();
    final manage=find.byKey(const ValueKey('manage-user-1'));
    await t.tap(manage);await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('admin-action-kind')));await t.pumpAndSettle();
    await t.tap(find.text('Изменить метку').last);await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('admin-action-badge')));await t.pumpAndSettle();
    await t.tap(find.text('SCAM').last);await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('admin-action-reason')),'Проверка тестового аккаунта');
    await tapText(t,'Проверить и подтвердить');
    expect(find.textContaining('SCAM заменит любую синюю галочку'),findsOneWidget);
    await tapText(t,'Применить');
    expect(api.badge,AdminBadge.scam);
    expect(api.walletStars,1);
    await tapText(t,'Закрыть');
    await t.tap(manage);await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('admin-action-kind')));await t.pumpAndSettle();
    await t.tap(find.text('Изменить метку').last);await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('admin-action-badge')));await t.pumpAndSettle();
    await t.tap(find.text('Без метки').last);await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('admin-action-reason')),'Снять учебную метку');
    await tapText(t,'Проверить и подтвердить');
    await tapText(t,'Применить');
    expect(api.badge,AdminBadge.none);
    await tapText(t,'Закрыть');
    await t.tap(manage);await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('admin-action-amount')),'1');
    await t.enterText(find.byKey(const Key('admin-action-reason')),'Проверка запрета');
    await tapText(t,'Проверить и подтвердить');
    api.denyMutation=true;
    await tapText(t,'Применить');
    expect(find.text('Доступ запрещён'),findsOneWidget);
    expect(find.text('Управление пользователем'),findsNothing);
    expect(find.text('@alice'),findsNothing);
    expect(api.signouts,1);
    expect(api.walletStars,1);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Fresh MFA writes tab state only after gate; restart validates server before home and logout clears', (t) async {
    final store=MemoryTabStorage();
    var now=DateTime.utc(2027,1,1,12);
    final first=FakeTabApi(TabSessionState(store,clock:()=>now));
    await t.pumpWidget(AdminApp(api:first));
    await t.pumpAndSettle();
    expect(store.value,isNull);
    await t.enterText(find.byKey(const Key('admin-email')),'admin@example.test');
    await t.enterText(find.byKey(const Key('admin-password')),'test-only-password');
    await tapText(t,'Войти');
    expect(store.value,isNull);
    await verify(t,'123456');
    expect(find.text('Сводка с сервера Pingr'),findsOneWidget);
    expect(store.value,isNotNull);
    await t.pumpWidget(const SizedBox());
    now=now.add(const Duration(minutes:10));
    final restarted=FakeTabApi(TabSessionState(store,clock:()=>now))..gateDelay=Completer<void>();
    await t.pumpWidget(AdminApp(api:restarted));
    await t.pump();
    expect(find.text('Проверяем сессию'),findsOneWidget);
    expect(find.text('Сводка с сервера Pingr'),findsNothing);
    expect(store.value,isNull);
    restarted.gateDelay!.complete();
    await t.pumpAndSettle();
    expect(restarted.restoreCalls,1);
    expect(restarted.gateCalls,1);
    expect(restarted.loginCalls,0);
    expect(restarted.tabRemaining,const Duration(minutes:5));
    expect(find.text('Сводка с сервера Pingr'),findsOneWidget);
    await t.tap(find.byTooltip('Выйти'));await t.pumpAndSettle();
    expect(store.value,isNull);
    expect(find.byKey(const Key('admin-email')),findsOneWidget);
    await t.pumpWidget(const SizedBox());
    final newTab=FakeTabApi(TabSessionState(store,clock:()=>now));
    await t.pumpWidget(AdminApp(api:newTab));await t.pumpAndSettle();
    expect(newTab.restoreCalls,0);
    expect(find.byKey(const Key('admin-email')),findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('Revoked allowlist, server expiry, or idle expiry cannot restore data', (t) async {
    for(final mode in ['denied','expired','idle']) {
      final store=MemoryTabStorage();
      var now=DateTime.utc(2027,1,1,12);
      TabSessionState(store,clock:()=>now).open('synthetic-token');
      if(mode=='idle') now=now.add(const Duration(minutes:15));
      final api=FakeTabApi(TabSessionState(store,clock:()=>now))
        ..allowData=mode!='denied'
        ..expiredOnServer=mode=='expired';
      await t.pumpWidget(AdminApp(api:api));await t.pumpAndSettle();
      expect(find.text('Сводка с сервера Pingr'),findsNothing);
      expect(store.value,isNull);
      if(mode=='denied') {
        expect(find.text('Доступ запрещён'),findsOneWidget);
        expect(api.gateCalls,1);
      } else {
        expect(find.byKey(const Key('admin-email')),findsOneWidget);
      }
      expect(api.restoreCalls,mode=='idle'?0:1);
      await t.pumpWidget(const SizedBox());
    }
  });
}
