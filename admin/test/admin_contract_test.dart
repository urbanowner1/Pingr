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
}
