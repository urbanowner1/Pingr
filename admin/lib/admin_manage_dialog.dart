import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'admin_api.dart';

/// Official account metadata, distinct from a user's editable text.
class AdminBadgeChip extends StatelessWidget {
  final AdminBadge badge;
  const AdminBadgeChip({super.key,required this.badge});
  @override
  Widget build(BuildContext context) {
    final colors=Theme.of(context).colorScheme;
    final color=switch(badge) {
      AdminBadge.verified=>const Color(0xFF75B2FF),
      AdminBadge.scam=>const Color(0xFFFF7777),
      AdminBadge.none=>colors.onSurfaceVariant,
    };
    return Chip(
      avatar:Icon(switch(badge) {
        AdminBadge.verified=>Icons.verified,
        AdminBadge.scam=>Icons.warning_amber_rounded,
        AdminBadge.none=>Icons.remove_circle_outline,
      },size:17,color:color),
      label:Text(badge.label,style:TextStyle(color:color,fontWeight:FontWeight.w600)),
      backgroundColor:color.withValues(alpha:.08),
    );
  }
}

class AdminManageDialog extends StatefulWidget {
  final AdminApi api;
  final AdminUser user;
  final AdminActionRequest? pending;
  final ValueChanged<AdminActionRequest?> onPendingChanged;
  final VoidCallback onChanged;
  final ValueChanged<bool> onAccessLost;
  const AdminManageDialog({super.key,required this.api,required this.user,
    this.pending,required this.onPendingChanged,required this.onChanged,
    required this.onAccessLost});
  @override
  State<AdminManageDialog> createState()=>_AdminManageDialogState();
}
class _AdminManageDialogState extends State<AdminManageDialog> {
  final _amount=TextEditingController(),_reason=TextEditingController();
  late AdminBadge _badge=widget.user.badge;
  AdminAction _action=AdminAction.grantCubes;
  AdminActionRequest? _pending;
  AdminActionResult? _result;
  String? _error;
  bool _busy=false,_confirming=false;

  @override
  void initState() {
    super.initState();
    _pending=widget.pending;
    if(_pending!=null && _pending!.userId!=widget.user.id) {
      throw StateError('Mismatched pending action');
    }
  }

  @override
  void dispose(){
    _amount.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if(_busy || _confirming || _pending!=null || _result!=null) return;
    final rawAmount=_amount.text.trim();
    final amount=RegExp(r'^\d+$').hasMatch(rawAmount)?int.tryParse(rawAmount):null;
    final AdminActionRequest request;
    try {
      request=AdminActionRequest.create(userId:widget.user.id,action:_action,
        amount:_action==AdminAction.setBadge?null:amount,
        badge:_action==AdminAction.setBadge?_badge:null,
        reason:_reason.text);
    } catch(error) {
      setState(()=>_error=safeMessage(error));
      return;
    }
    setState((){_confirming=true;_error=null;});
    final accepted=await showDialog<bool>(
      context:context,barrierDismissible:false,
      builder:(dialog)=>AlertDialog(
        title:const Text('Подтвердите действие'),
        content:SingleChildScrollView(child:Column(
          crossAxisAlignment:CrossAxisAlignment.stretch,mainAxisSize:MainAxisSize.min,children:[
            Text('Получатель: @${widget.user.username} · ID ${widget.user.id}'),
            const SizedBox(height:12),
            Text(request.description,style:Theme.of(dialog).textTheme.titleLarge),
            const SizedBox(height:12),
            Text('Причина: ${request.reason}'),
            if(request.badge==AdminBadge.scam)...[
              const SizedBox(height:8),
              const Text('Публичное предупреждение SCAM заменит любую синюю галочку. Убедитесь, что есть основания.'),
            ],
            if(request.badge==AdminBadge.verified && widget.user.badge==AdminBadge.scam)...[
              const SizedBox(height:8),
              const Text('Предупреждение SCAM будет снято и заменено верификацией.'),
            ],
            const SizedBox(height:12),
            const Text('Действие будет записано в административный аудит.'),
          ],
        )),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(dialog,false),child:const Text('Отмена')),
          FilledButton(key:const Key('confirm-admin-action'),
            onPressed:()=>Navigator.pop(dialog,true),child:const Text('Применить')),
        ],
      ),
    );
    if(!mounted) return;
    setState(()=>_confirming=false);
    if(accepted!=true) return;
    await _submit(request);
  }

  Future<void> _submit(AdminActionRequest request) async {
    if(!mounted || _busy) return;
    if(_pending!=null && _pending!.id!=request.id) return;
    setState((){_pending=request;_busy=true;_error=null;});
    widget.onPendingChanged(request);
    try {
      final result=await widget.api.applyAction(request);
      if(!mounted)return;
      setState((){_result=result;_pending=null;});
      widget.onPendingChanged(null);
      widget.onChanged();
    } on AccessDenied {
      if(mounted) widget.onAccessLost(true);
    } on SessionExpired {
      if(mounted) widget.onAccessLost(false);
    } on AdminActionRejected catch(error) {
      if(mounted) {
        setState((){_error='Не выполнено. ${error.message}';_pending=null;});
        widget.onPendingChanged(null);
      }
    } catch(_) {
      if(mounted) {
        setState(()=>_error='Результат не подтверждён. Прежде чем создавать новое действие, повторите этот запрос или проверьте аудит.');
      }
    } finally {
      if(mounted) setState(()=>_busy=false);
    }
  }

  Widget _details(AdminUser user)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('@${user.username} · ID ${user.id}',style:Theme.of(context).textTheme.titleLarge),
    const SizedBox(height:8),
    Text('Покупные кубки: ${user.stars??'—'}'),
    Text('Premium: ${user.premium?'активен':'не активен'} · до ${dateLabel(user.premiumUntil)}'),
    AdminBadgeChip(badge:user.badge),
  ]);

  Widget _resultPanel(AdminActionResult result)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[
      const Icon(Icons.check_circle_outline,color:Color(0xFF75D9AB)),
      const SizedBox(width:8),
      Expanded(child:Text(result.replayed?'Уже выполнено. Повторно не начислено.':'Выполнено',
        style:Theme.of(context).textTheme.titleLarge)),
    ]),
    const SizedBox(height:12),
    Text('Покупные кубки после операции: ${result.stars??'—'}'),
    Text('Premium до: ${dateLabel(result.premiumUntil)}'),
    AdminBadgeChip(badge:result.badge),
    Text('Время: ${dateLabel(result.createdAt)}'),
    Text('ID операции: ${result.id}',style:Theme.of(context).textTheme.bodySmall),
    const SizedBox(height:8),
    const Text('Состояние получено от сервера. Список обновляется.'),
  ]);

  Widget _requestForm()=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    DropdownButtonFormField<AdminAction>(key:const Key('admin-action-kind'),value:_action,
      decoration:const InputDecoration(labelText:'Операция'),
      isExpanded:true,items:[for(final a in AdminAction.values)
        DropdownMenuItem(value:a,child:Text(a.label))],
      onChanged:_confirming?null:(v){if(v!=null)setState((){_action=v;_amount.clear();_error=null;});}),
    const SizedBox(height:12),
    if(_action==AdminAction.setBadge)...[
      DropdownButtonFormField<AdminBadge>(key:const Key('admin-action-badge'),value:_badge,
        decoration:const InputDecoration(labelText:'Новая метка'),
        items:[for(final b in AdminBadge.values)
          DropdownMenuItem(value:b,child:Text(b.label))],
        onChanged:(v){if(v!=null)setState(()=>_badge=v);}),
      const SizedBox(height:6),
      const Text('Верификация — синяя галочка. SCAM — красное предупреждение. Метки взаимоисключающие. «Без метки» снимает любую из них.'),
    ] else
      TextField(key:const Key('admin-action-amount'),controller:_amount,
        keyboardType:TextInputType.number,
        inputFormatters:[FilteringTextInputFormatter.digitsOnly,LengthLimitingTextInputFormatter(5)],
        decoration:InputDecoration(labelText:_action==AdminAction.grantCubes?'Количество кубков':'Дни Premium',
          helperText:'От 1 до ${_action.max}')),
    const SizedBox(height:12),
    TextField(key:const Key('admin-action-reason'),controller:_reason,maxLength:240,
      maxLines:1,decoration:const InputDecoration(labelText:'Причина (обязательно)',
        hintText:'Обоснование для аудита')),
    const Text('Причина сохраняется в аудите. Не вводите пароли, коды или секреты.'),
    const SizedBox(height:12),
    FilledButton(key:const Key('review-admin-action'),onPressed:_confirming?null:_confirm,
      child:const Text('Проверить и подтвердить')),
  ]);

  @override
  Widget build(BuildContext context)=>PopScope(canPop:!_busy && !_confirming,
    child:AlertDialog(
      scrollable:true,title:const Text('Управление пользователем'),
      content:SizedBox(width:440,child:Column(mainAxisSize:MainAxisSize.min,
        crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          if(_result==null)_details(widget.user),
          const Divider(height:24),
          if(_result!=null)_resultPanel(_result!)
          else if(_pending!=null)...[
            Text(_pending!.description,style:Theme.of(context).textTheme.titleLarge),
            Text('Причина: ${_pending!.reason}'),
            Text('ID запроса: ${_pending!.id}',style:Theme.of(context).textTheme.bodySmall),
            if(!_busy)...[
              const SizedBox(height:10),
              const Text('Запрос уже отправлялся. Повтор использует тот же идентификатор и не начислит дважды.'),
              FilledButton(key:const Key('retry-admin-action'),onPressed:()=>_submit(_pending!),
                child:const Text('Повторить тот же запрос')),
            ],
          ] else _requestForm(),
          if(_busy)...[const SizedBox(height:12),const LinearProgressIndicator(),
            const Text('Ожидаем подтверждение сервера…')],
          if(_error!=null)...[const SizedBox(height:12),
            Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error))],
        ]),
      ),
      actions:[
        TextButton(onPressed:_busy||_confirming?null:()=>Navigator.pop(context),
          child:const Text('Закрыть')),
      ],
    ),
  );
}
