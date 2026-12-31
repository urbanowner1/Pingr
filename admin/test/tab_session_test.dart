import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr_admin/tab_session.dart';

class MemoryTabStorage implements TabStorage {
  String? value;
  @override String? read()=>value;
  @override void write(String data)=>value=data;
  @override void clear()=>value=null;
}

void main() {
  test('Reload consumes only its tab record and preserves both deadlines',() {
    final store=MemoryTabStorage();
    var now=DateTime.utc(2027,1,1,12);
    final first=TabSessionState(store,clock:()=>now);
    expect(first.takeSaved(),isNull);
    expect(first.open('synthetic-refresh'),isTrue);
    final data=jsonDecode(store.value!) as Map;
    expect(data.keys.toSet(),{'refresh','started','active'});
    expect(data['refresh'],'synthetic-refresh');
    now=now.add(const Duration(minutes:10));
    final restarted=TabSessionState(store,clock:()=>now);
    final saved=restarted.takeSaved()!;
    // No browser state is available while server verification is pending.
    expect(store.value,isNull);
    expect(restarted.isOpen,isFalse);
    expect(restarted.open('rotated-refresh',previous:saved),isTrue);
    expect(restarted.remaining,const Duration(minutes:5));
    expect(restarted.rotate('next-refresh'),isTrue);
    expect(restarted.remaining,const Duration(minutes:5));
    expect((jsonDecode(store.value!) as Map)['refresh'],'next-refresh');
    expect(TabSessionState(MemoryTabStorage(),clock:()=>now).takeSaved(),isNull);
    restarted.clear();
    expect(store.value,isNull);
    expect(TabSessionState(store,clock:()=>now).takeSaved(),isNull);
  });
  test('Idle and absolute limits survive token rotation and refresh',() {
    final store=MemoryTabStorage();
    var now=DateTime.utc(2027,1,1,12);
    final first=TabSessionState(store,clock:()=>now);
    first.open('synthetic-refresh');
    // Keep active for almost eight hours, then refresh a final time.
    for(var i=0;i<47;i++) {
      now=now.add(const Duration(minutes:10));
      expect(first.touch(),isTrue);
      expect(first.rotate('rotated-$i'),isTrue);
    }
    expect(first.remaining,const Duration(minutes:10));
    now=now.add(const Duration(minutes:9));
    final restarted=TabSessionState(store,clock:()=>now);
    expect(restarted.open('renewed',previous:restarted.takeSaved()),isTrue);
    expect(restarted.remaining,const Duration(minutes:1));
    expect(restarted.touch(),isTrue);
    expect(restarted.remaining,const Duration(minutes:1));
    now=now.add(const Duration(minutes:1));
    expect(restarted.touch(),isFalse);
    expect(restarted.rotate('unexpected'),isFalse);
    expect(TabSessionState(store,clock:()=>now).takeSaved(),isNull);
    expect(store.value,isNull);
  });
  test('Idle expiry, clock rollback and malformed records are discarded',() {
    final store=MemoryTabStorage();
    var now=DateTime.utc(2027,1,1,12);
    final first=TabSessionState(store,clock:()=>now);
    first.open('synthetic-refresh');
    now=now.add(const Duration(minutes:15));
    expect(TabSessionState(store,clock:()=>now).takeSaved(),isNull);
    expect(store.value,isNull);
    first.open('synthetic-refresh');
    now=now.subtract(const Duration(minutes:1));
    expect(TabSessionState(store,clock:()=>now).takeSaved(),isNull);
    store.value='{"refresh":"only-a-token"}';
    expect(TabSessionState(store,clock:()=>now).takeSaved(),isNull);
    expect(store.value,isNull);
  });
}
