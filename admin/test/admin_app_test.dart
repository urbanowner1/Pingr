import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr_admin/admin_app.dart';
import 'package:pingr_admin/admin_api.dart';

const overview=Overview(users:2,wallets:1,stars:1,coins:17,payments:3,confirmed:1,
  pending:2,review:0,confirmedRub:1,ledgerEntries:1);

class FakeApi implements AdminApi {
  bool approved=true, enrolled=true, verified=false, allowData=true;
  int gateCalls=0, loginCalls=0, signouts=0, userRequests=0;
  String? search;
  int? offset,userFilter;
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
    return o==0 ? const ResultPage([AdminUser(1,'alice',1,17,false)],25)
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
  Future<void> signOut() async{signouts++;verified=false;}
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
}
