import 'package:flutter_test/flutter_test.dart';
import 'package:pingr_admin/admin_api.dart';

void main(){
  test('Overview parses only aggregate data and keeps decimal amounts',(){
    final o=Overview.fromJson({
      'users_total':2,'wallets_total':1,'stars_total':1,'coins_total':'17',
      'payments_total':3,'payments_confirmed':1,'payments_pending':2,
      'payments_review':0,'confirmed_amount_rub':'1.09','ledger_entries_total':1,
      'private_email':'not used',
    });
    expect(o.stars,1);
    expect(o.coins,17);
    expect(money(o.confirmedRub),'1,09 ₽');
  });
  test('User with no wallet is not shown as zero, pagination bounded',(){
    final p=ResultPage.fromJson({
      'items':[{'id':7,'username':'alice','coins':null,'stars':null,'premium':false}],
      'has_more':true,'next_offset':25,
    },AdminUser.fromJson,0);
    expect(p.items.single.stars,isNull);
    expect(p.nextOffset,25);
    expect(()=>ResultPage.fromJson({'items':[],'has_more':true,'next_offset':10001},AdminUser.fromJson,0),throwsA(isA<AdminFailure>()));
  });
  test('Unknown API errors do not reveal bodies or credential details',(){
    expect(safeMessage(StateError('sensitive raw data')),isNot(contains('sensitive')));
    expect(safeMessage(const AccessDenied()),contains('Нет доступа'));
  });

  test('Admin action bounds, required reason, badge and UUID contract',(){
    AdminActionRequest action(AdminAction a,{int? amount,AdminBadge? badge,String reason='Причина'})=>
      AdminActionRequest.create(userId:4,action:a,reason:reason,amount:amount,badge:badge);
    final cubes=action(AdminAction.grantCubes,amount:10000);
    final premium=action(AdminAction.extendPremium,amount:365);
    final badge=action(AdminAction.setBadge,badge:AdminBadge.scam);
    expect(cubes.params,{
      'p_action_id':cubes.id,'p_user_id':4,'p_action':'grant_cubes',
      'p_amount':10000,'p_badge':null,'p_reason':'Причина',
    });
    expect(premium.params['p_amount'],365);
    expect(badge.params['p_badge'],'scam');
    expect(action(AdminAction.setBadge,badge:AdminBadge.none).params['p_badge'],'none');
    expect(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$').hasMatch(cubes.id),isTrue);
    expect(cubes.id,isNot(premium.id));
    expect(()=>action(AdminAction.grantCubes,amount:10001),throwsA(isA<AdminActionRejected>()));
    expect(()=>action(AdminAction.extendPremium,amount:366),throwsA(isA<AdminActionRejected>()));
    expect(()=>action(AdminAction.grantCubes,amount:0),throwsA(isA<AdminActionRejected>()));
    expect(()=>action(AdminAction.setBadge,badge:AdminBadge.none,reason:' '),throwsA(isA<AdminActionRejected>()));
    expect(()=>AdminActionResult.fromJson({
      'action_id':premium.id,'user_id':4,'action':'grant_cubes','replayed':false,'stars':10000,'badge':'none',
    },cubes),throwsA(isA<AdminActionUncertain>()));
  });
}
