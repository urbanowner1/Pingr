import 'package:flutter/material.dart';
import 'admin_api.dart';
import 'admin_theme.dart';
import 'admin_manage_dialog.dart';

class AdminHome extends StatefulWidget {
  final AdminApi api;
  final Overview initial;
  final VoidCallback onSignOut;
  final ValueChanged<bool> onAccessLost;
  const AdminHome({super.key,required this.api,required this.initial,
      required this.onSignOut,required this.onAccessLost});
  @override
  State<AdminHome> createState()=>_AdminHomeState();
}
class _AdminHomeState extends State<AdminHome> {
  static const labels=['Обзор','Пользователи','Платежи','Журнал','Аудит'];
  static const icons=[Icons.dashboard_outlined,Icons.people_outline,Icons.payments_outlined,Icons.receipt_long_outlined,Icons.fact_check_outlined];
  final _query=TextEditingController();
  late Overview _overview=widget.initial;
  int _section=0,_offset=0,_request=0;
  int? _next,_filterId;
  String? _filterName,_error;
  String _search='';
  bool _loading=false;
  List<AdminUser> _users=[];
  List<AdminPayment> _payments=[];
  List<LedgerRecord> _ledger=[];
  List<AdminAudit> _audit=[];
  final Map<int,AdminActionRequest> _pendingActions={};

  @override
  void dispose(){
    _request++;
    _query.dispose();
    super.dispose();
  }

  void _switch(int next,{AdminUser? user}){
    setState((){
      _section=next;_offset=0;_next=null;_error=null;
      _filterId=user?.id;_filterName=user?.username;
      _users=[];_payments=[];_ledger=[];_audit=[];
    });
    _load();
  }
  void _searchUsers(){
    setState((){_search=_query.text.trim();_offset=0;});
    _load();
  }
  void _page(int offset){
    if(offset<0 || offset>10000 || _loading) return;
    setState(()=>_offset=offset);
    _load();
  }
  Future<void> _load() async {
    final generation=++_request,section=_section,offset=_offset,filter=_filterId,search=_search;
    setState((){
      _loading=true;_error=null;_next=null;
      _users=[];_payments=[];_ledger=[];_audit=[];
    });
    try {
      final Future<Object> task=switch(section){
        0=>widget.api.overview(),
        1=>widget.api.users(search,offset),
        2=>widget.api.payments(offset,userId:filter),
        3=>widget.api.ledger(offset,userId:filter),
        _=>widget.api.audit(offset,userId:filter),
      };
      final result=await task;
      if(!mounted || generation!=_request) return;
      setState((){
        if(result is Overview) {_overview=result;}
        else if(result is ResultPage<AdminUser>) {_users=result.items;_next=result.nextOffset;}
        else if(result is ResultPage<AdminPayment>) {_payments=result.items;_next=result.nextOffset;}
        else if(result is ResultPage<LedgerRecord>) {_ledger=result.items;_next=result.nextOffset;}
        else if(result is ResultPage<AdminAudit>) {_audit=result.items;_next=result.nextOffset;}
      });
    } on AccessDenied {
      if(mounted && generation==_request) widget.onAccessLost(true);
    } on SessionExpired {
      if(mounted && generation==_request) widget.onAccessLost(false);
    } catch (e) {
      if(mounted && generation==_request) setState(()=>_error=safeMessage(e));
    } finally {
      if(mounted && generation==_request) setState(()=>_loading=false);
    }
  }

  Widget _metric(String label,String value,IconData icon){
    final theme=Theme.of(context);
    return Card(child:Padding(padding:const EdgeInsets.all(18),
      child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Icon(icon,color:theme.colorScheme.primary),const SizedBox(height:12),
        Text(value,style:theme.textTheme.headlineSmall?.copyWith(fontWeight:FontWeight.w800)),
        const SizedBox(height:6),
        Text(label,style:theme.textTheme.bodyMedium?.copyWith(color:theme.colorScheme.onSurfaceVariant)),
      ]),
    ));
  }
  Widget _overviewBody()=>LayoutBuilder(builder:(context,bounds){
    final values=< (String,String,IconData)>[
      ('Пользователи','${_overview.users}',Icons.people_outline),
      ('Кошельки','${_overview.wallets}',Icons.account_balance_wallet_outlined),
      ('Покупные кубки','${_overview.stars}',Icons.emoji_events_outlined),
      ('Кубки за активность','${_overview.coins}',Icons.bolt_outlined),
      ('Всего платежей','${_overview.payments}',Icons.payments_outlined),
      ('Подтверждённые','${_overview.confirmed}',Icons.check_circle_outline),
      ('Ожидающие','${_overview.pending}',Icons.schedule),
      ('На проверке','${_overview.review}',Icons.warning_amber_outlined),
      ('Сумма подтверждённых',money(_overview.confirmedRub),Icons.account_balance_outlined),
      ('Записей журнала','${_overview.ledgerEntries}',Icons.receipt_long_outlined),
    ];
    final cols=bounds.maxWidth>=1040?4:bounds.maxWidth>=700?3:bounds.maxWidth>=420?2:1;
    final width=(bounds.maxWidth-12*(cols-1))/cols;
    return Wrap(spacing:12,runSpacing:12,children:[
      for(final v in values) SizedBox(width:width,child:_metric(v.$1,v.$2,v.$3)),
    ]);
  });

  Future<void> _manageUser(AdminUser u) async {
    await showDialog<void>(
      context:context,barrierDismissible:false,
      builder:(_)=>AdminManageDialog(
        api:widget.api,user:u,pending:_pendingActions[u.id],
        onPendingChanged:(request){
          if(!mounted)return;
          setState((){
            if(request==null) {_pendingActions.remove(u.id);}
            else {_pendingActions[u.id]=request;}
          });
        },
        onChanged:(){if(mounted)_load();},
        onAccessLost:widget.onAccessLost,
      ),
    );
  }

  Widget _userCard(AdminUser u)=>Card(child:Padding(padding:const EdgeInsets.all(16),
    child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[
        CircleAvatar(child:Text(u.username.isEmpty?'?':u.username.characters.first.toUpperCase())),
        const SizedBox(width:12),
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text('@${u.username}',style:Theme.of(context).textTheme.titleMedium),
          Text('ID ${u.id} · ${u.premium?'Premium':'Обычный аккаунт'}'),
          if(u.premiumUntil!=null)Text('До ${dateLabel(u.premiumUntil)}'),
        ])),
      ]),
      const SizedBox(height:8),
      AdminBadgeChip(badge:u.badge),
      if(_pendingActions.containsKey(u.id))
        const Text('Есть неподтверждённое действие. Откройте управление для повтора того же запроса.'),
      const SizedBox(height:12),
      Wrap(spacing:16,runSpacing:8,children:[
        Text('Покупные кубки: ${u.stars ?? '—'}'),
        Text('Кубки за активность: ${u.coins ?? '—'}'),
      ]),
      const SizedBox(height:10),
      Wrap(spacing:8,runSpacing:6,children:[
        FilledButton.icon(key:ValueKey('manage-user-${u.id}'),onPressed:()=>_manageUser(u),
          icon:const Icon(Icons.tune),label:const Text('Управление')),
        OutlinedButton(onPressed:()=>_switch(2,user:u),child:const Text('Платежи')),
        OutlinedButton(onPressed:()=>_switch(3,user:u),child:const Text('Журнал')),
        OutlinedButton(onPressed:()=>_switch(4,user:u),child:const Text('Аудит')),
      ]),
    ]),
  ));

  Widget _paymentCard(AdminPayment p){
    final colors=Theme.of(context).colorScheme;
    final success=p.status=='succeeded';
    final bad=const ['failed','canceled','refunded','review'].contains(p.status);
    final color=success?const Color(0xFF75D9AB):bad?colors.error:colors.tertiary;
    return Card(child:Padding(padding:const EdgeInsets.all(16),
      child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Wrap(spacing:12,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[
          Text('Заказ №${p.id}',style:Theme.of(context).textTheme.titleMedium),
          Chip(label:Text(paymentStatus(p.status),style:TextStyle(color:color)),
            backgroundColor:color.withValues(alpha:.10)),
          Text(money(p.rub),style:Theme.of(context).textTheme.titleLarge),
        ]),
        const SizedBox(height:8),
        Text('@${p.username} · UID ${p.userId} · ${p.provider}'),
        Text('Кубки: ${p.stars}${p.packId==null?'':' · Пакет ${p.packId}'}'),
        Text('Создан: ${dateLabel(p.createdAt)} · Оплата: ${dateLabel(p.paidAt)}'),
      ]),
    ));
  }

  Widget _ledgerCard(LedgerRecord l)=>Card(child:Padding(padding:const EdgeInsets.all(16),
    child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Wrap(spacing:12,runSpacing:8,children:[
        Text('Запись №${l.id}',style:Theme.of(context).textTheme.titleMedium),
        Text('${l.delta>=0?'+':''}${l.delta} ${l.currency=='stars'?'покупных кубков':l.currency=='coins'?'кубков за активность':'ед.'}',
          style:TextStyle(fontWeight:FontWeight.w700,
            color:l.delta>=0?const Color(0xFF75D9AB):Theme.of(context).colorScheme.error)),
      ]),
      const SizedBox(height:8),
      Text('@${l.username} · UID ${l.userId} · ${dateLabel(l.createdAt)}'),
      if(l.reason!=null) Text('Причина: ${l.reason}'),
      if(l.reference!=null) Text('Связь: ${l.reference}'),
    ]),
  ));

  Widget _auditCard(AdminAudit a)=>Card(child:Padding(padding:const EdgeInsets.all(16),
    child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(a.action.label,style:Theme.of(context).textTheme.titleMedium),
      const SizedBox(height:6),
      Text('@${a.username} · UID ${a.userId} · ${dateLabel(a.createdAt)}'),
      Text('Причина: ${a.reason}'),
      if(a.amount!=null)Text('Значение: ${a.amount}'),
      if(a.requestedBadge!=null)Text('Запрошенная метка: ${a.requestedBadge!.label}'),
      const SizedBox(height:8),
      Text('Результат: ${a.stars??'—'} покупных кубков · Premium до ${dateLabel(a.premiumUntil)}'),
      AdminBadgeChip(badge:a.resultBadge),
      Text('Администратор: ${a.actorRef}',style:Theme.of(context).textTheme.bodySmall),
      SelectableText('Операция: ${a.id}',style:Theme.of(context).textTheme.bodySmall),
    ]),
  ));

  Widget _panel(){
    final theme=Theme.of(context);
    return ListView(
      padding:const EdgeInsets.all(20),
      children:[
        Text(labels[_section],style:theme.textTheme.headlineMedium?.copyWith(fontWeight:FontWeight.w800)),
        const SizedBox(height:5),
        Text(switch(_section){
          0=>'Сводка с сервера Pingr',
          1=>'Поиск пользователей по username',
          2=>'История платежей и подтверждённые суммы',
          3=>'Движения валют · только метаданные',
          _=>'Подтверждённые административные действия и причины',
        },style:TextStyle(color:theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height:18),
        if(_section==1)
          Wrap(spacing:10,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[
            SizedBox(width:260,child:TextField(key:const Key('user-search'),controller:_query,
              maxLength:64,decoration:const InputDecoration(labelText:'Начало username',counterText:''),
              onSubmitted:(_)=>_searchUsers())),
            FilledButton(onPressed:_loading?null:_searchUsers,child:const Text('Найти')),
          ]),
        if(_filterId!=null)
          Wrap(children:[InputChip(label:Text('@${_filterName??_filterId}'),
            onDeleted:()=>_switch(_section))]),
        if(_loading)...[
          const SizedBox(height:14),const LinearProgressIndicator(),
          const SizedBox(height:8),const Text('Загружаем данные…'),
        ],
        if(_error!=null)...[
          const SizedBox(height:12),
          Text(_error!,style:TextStyle(color:theme.colorScheme.error)),
          OutlinedButton(onPressed:_loading?null:_load,child:const Text('Повторить')),
        ],
        if(!_loading && _error==null)...[
          if(_section==0)_overviewBody(),
          if(_section==1)...[
            if(_users.isEmpty)const Text('Пользователи не найдены'),
            for(final u in _users)Padding(padding:const EdgeInsets.only(top:10),child:_userCard(u)),
          ],
          if(_section==2)...[
            if(_payments.isEmpty)const Text('Платежей нет'),
            for(final p in _payments)Padding(padding:const EdgeInsets.only(top:10),child:_paymentCard(p)),
          ],
          if(_section==3)...[
            if(_ledger.isEmpty)const Text('Записей нет'),
            for(final l in _ledger)Padding(padding:const EdgeInsets.only(top:10),child:_ledgerCard(l)),
          ],
          if(_section==4)...[
            if(_audit.isEmpty)const Text('Административных действий пока нет'),
            for(final a in _audit)Padding(padding:const EdgeInsets.only(top:10),child:_auditCard(a)),
          ],
          if(_section!=0)...[
            const SizedBox(height:18),
            Wrap(spacing:12,runSpacing:10,crossAxisAlignment:WrapCrossAlignment.center,children:[
              OutlinedButton(onPressed:_offset>0?()=>_page((_offset-25).clamp(0,10000).toInt()):null,child:const Text('Назад')),
              Text('Страница ${_offset~/25+1}'),
              FilledButton(onPressed:_next!=null?()=>_page(_next!):null,child:const Text('Далее')),
            ]),
          ],
        ],
        const SizedBox(height:24),
      ],
    );
  }

  @override
  Widget build(BuildContext context)=>LayoutBuilder(builder:(context,bounds){
    final wide=bounds.maxWidth>=840;
    return Scaffold(
      appBar:AppBar(
        title:const PingrBrand(size:36),
        actions:[
          IconButton(tooltip:'Обновить',onPressed:_loading?null:_load,icon:const Icon(Icons.refresh)),
          IconButton(tooltip:'Выйти',onPressed:widget.onSignOut,icon:const Icon(Icons.logout)),
          const SizedBox(width:8),
        ],
      ),
      body:wide?Row(children:[
        SizedBox(width:222,child:NavigationRail(
          extended:true,selectedIndex:_section,onDestinationSelected:_switch,
          leading:const Padding(padding:EdgeInsets.all(12),child:Chip(label:Text('Управление'))),
          destinations:[for(var i=0;i<labels.length;i++)NavigationRailDestination(icon:Icon(icons[i]),label:Text(labels[i]))],
        )),
        const VerticalDivider(width:1),
        Expanded(child:_panel()),
      ]):_panel(),
      bottomNavigationBar:wide?null:NavigationBar(
        selectedIndex:_section,onDestinationSelected:_switch,
        labelBehavior:NavigationDestinationLabelBehavior.onlyShowSelected,
        destinations:[for(var i=0;i<labels.length;i++)NavigationDestination(icon:Icon(icons[i]),label:labels[i])],
      ),
    );
  });
}
