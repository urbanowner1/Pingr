import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'admin_api.dart';
import 'admin_home.dart';
import 'admin_theme.dart';

enum _Gate { restoring, login, mfa, denied, home }

class AdminApp extends StatefulWidget {
  final AdminApi api;
  const AdminApp({super.key,required this.api});
  @override
  State<AdminApp> createState()=>_AdminAppState();
}
class _AdminAppState extends State<AdminApp> with WidgetsBindingObserver {
  final _email=TextEditingController(), _password=TextEditingController(), _code=TextEditingController();
  final _navigatorKey=GlobalKey<NavigatorState>();
  _Gate _gate=_Gate.login;
  bool _busy=false, _closing=false;
  String? _error, _factorId;
  List<MfaFactor> _factors=[];
  MfaEnrollment? _enrollment;
  Overview? _overview;
  late final StreamSubscription<void> _authEvents;
  Timer? _idle;
  int _epoch=0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_keyboardActivity);
    _authEvents=widget.api.revoked.listen((_) {
      if(mounted && !_closing) _exit(message:'Сессия истекла. Войдите заново.');
    },onError:(_){
      // A restore failure is handled by its own awaited operation.
      if(mounted && !_closing && (_gate==_Gate.home || _gate==_Gate.mfa)) {
        _exit(message:'Сессия недоступна. Войдите заново.');
      }
    });
    if(widget.api is TabRestorableAdminApi) {
      _gate=_Gate.restoring;
      _restore();
    }
  }

  TabRestorableAdminApi? get _tabApi=>widget.api is TabRestorableAdminApi
      ?widget.api as TabRestorableAdminApi:null;

  Future<void> _restore() async {
    await _run((epoch) async {
      final data=await _tabApi!.restoreTab();
      if(!mounted || epoch!=_epoch) return;
      if(data==null) {
        setState(()=>_gate=_Gate.login);
        return;
      }
      final remaining=_tabApi!.tabRemaining;
      if(remaining==null || remaining<=Duration.zero) throw const SessionExpired();
      setState((){_overview=data;_gate=_Gate.home;});
      // An F5 by itself does not extend the saved idle/absolute deadline.
      _scheduleDeadline();
    });
    if(mounted && _gate==_Gate.restoring && !_closing) {
      await _exit(message:'Не удалось восстановить сессию. Войдите заново.');
    }
  }

  bool _keyboardActivity(KeyEvent event) {
    if(event is KeyDownEvent || event is KeyRepeatEvent) _activity();
    return false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if(state==AppLifecycleState.resumed && _gate==_Gate.home && _tabApi!=null) {
      // Browser background timers may be throttled; check the absolute
      // wall-clock deadline on resume without treating focus as activity.
      _scheduleDeadline();
    }
  }

  @override
  void dispose() {
    _idle?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_keyboardActivity);
    _authEvents.cancel();
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  void _scheduleDeadline() {
    _idle?.cancel();
    if(_gate!=_Gate.mfa && _gate!=_Gate.home) return;
    final remaining=_gate==_Gate.home && _tabApi!=null
        ?_tabApi!.tabRemaining??Duration.zero
        :const Duration(minutes:15);
    if(remaining<=Duration.zero) {
      _exit(message:'Сессия истекла. Войдите заново.');
    } else {
      _idle=Timer(remaining,()=>_exit(message:'Сессия закрыта по истечении времени.'));
    }
  }

  void _activity() {
    if(_closing || (_gate!=_Gate.home && _gate!=_Gate.mfa)) return;
    if(_gate==_Gate.home && _tabApi!=null && !_tabApi!.touchTab()) {
      _exit(message:'Сессия истекла. Войдите заново.');
      return;
    }
    _scheduleDeadline();
  }

  void _clear(_Gate gate,String? message) {
    _epoch++;
    _idle?.cancel();
    // Remove any action/confirmation dialogs so no private user details stay
    // visible after access is revoked or the session times out.
    _navigatorKey.currentState?.popUntil((route)=>route.isFirst);
    _email.clear();
    _password.clear();
    _code.clear();
    setState((){
      _gate=gate; _error=message; _overview=null; _enrollment=null;
      _factors=[]; _factorId=null; _busy=false;
    });
  }

  Future<void> _exit({bool denied=false,String? message}) async {
    if(_closing || !mounted) return;
    _closing=true;
    _clear(denied?_Gate.denied:_Gate.login,message);
    setState(()=>_busy=true);
    try { await widget.api.signOut(); }
    catch (_) { /* no sensitive error details */ }
    finally {
      _closing=false;
      if(mounted) setState(()=>_busy=false);
    }
  }

  Future<void> _run(Future<void> Function(int) action) async {
    if(_busy || _closing) return;
    final epoch=++_epoch;
    setState((){_busy=true;_error=null;});
    try {
      await action(epoch);
    } on AccessDenied {
      if(mounted && epoch==_epoch) await _exit(denied:true);
    } on SessionExpired {
      if(mounted && epoch==_epoch) await _exit(message:'Сессия истекла. Войдите заново.');
    } catch (e) {
      if(mounted && epoch==_epoch) setState(()=>_error=safeMessage(e));
    } finally {
      if(mounted && epoch==_epoch) setState(()=>_busy=false);
    }
  }

  Future<void> _login() async {
    final email=_email.text.trim(), password=_password.text;
    if(!email.contains('@') || password.isEmpty) {
      setState(()=>_error='Введите email и пароль.');
      return;
    }
    await _run((epoch) async {
      _password.clear();
      final factors=await widget.api.signIn(email,password);
      if(!mounted || epoch!=_epoch) return;
      setState((){
        _gate=_Gate.mfa; _factors=factors; _factorId=factors.firstOrNull?.id;
        _email.clear();
      });
      _activity();
    });
  }

  Future<void> _enroll() => _run((epoch) async {
    final enrollment=await widget.api.enrollTotp();
    if(!mounted || epoch!=_epoch) return;
    setState((){_enrollment=enrollment;_factorId=enrollment.id;});
    _activity();
  });

  Future<void> _verify() async {
    final id=_factorId,code=_code.text.trim();
    if(id==null || !RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(()=>_error='Введите код из шести цифр.');
      return;
    }
    await _run((epoch) async {
      _code.clear();
      await widget.api.verifyTotp(id,code);
      if(!mounted || epoch!=_epoch) return;
      // A verified TOTP secret is no longer needed, even if the next
      // dashboard request fails temporarily.
      setState((){_enrollment=null;_factors=[MfaFactor(id,'Приложение-аутентификатор')];});
      // Do not open the dashboard until this AAL2 server call succeeds.
      final data=await widget.api.overview();
      if(!mounted || epoch!=_epoch) return;
      // Only a completed MFA ceremony and successful server gate may
      // create a renewable tab-scoped session record.
      _tabApi?.rememberVerifiedTab();
      setState((){
        _overview=data;_gate=_Gate.home;_enrollment=null;_factors=[];_factorId=null;
      });
      _activity();
    });
  }

  InputDecoration _input(String label,IconData icon)=>InputDecoration(labelText:label,prefixIcon:Icon(icon));

  Widget _welcome(BuildContext context) {
    final t=Theme.of(context);
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      DecoratedBox(decoration:BoxDecoration(
        color:t.colorScheme.primaryContainer,borderRadius:BorderRadius.circular(12)),
        child:Padding(padding:const EdgeInsets.symmetric(horizontal:14,vertical:9),
          child:Text('TEAMURBAN  /  PINGR',style:t.textTheme.labelLarge?.copyWith(
            color:t.colorScheme.onPrimaryContainer,letterSpacing:1.5)))),
      const SizedBox(height:24),
      Text('Управляйте\nPingr уверенно.',style:t.textTheme.headlineLarge?.copyWith(fontSize:42)),
      const SizedBox(height:14),
      Text('Сводка проекта, пользователи, платежи и журнал движений. Всё в одной панели управления.',
          style:t.textTheme.bodyLarge?.copyWith(color:t.colorScheme.onSurfaceVariant,height:1.6)),
      const SizedBox(height:30),
      for(final item in const [
        (Icons.verified_user_outlined,'Доступ только по разрешению'),
        (Icons.security_outlined,'Обязательная двухфакторная защита'),
        (Icons.fact_check_outlined,'Изменения только после подтверждения'),
      ]) Padding(padding:const EdgeInsets.only(bottom:13),child:Row(children:[
        Icon(item.$1,color:t.colorScheme.secondary,size:21),const SizedBox(width:12),
        Expanded(child:Text(item.$2,style:t.textTheme.bodyMedium)),
      ])),
    ]);
  }

  Widget _gateCard(BuildContext context){
    final theme=Theme.of(context);
    final form=ConstrainedBox(constraints:const BoxConstraints(maxWidth:440),
          child:Card(child:Padding(padding:const EdgeInsets.all(28),
            child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              const PingrBrand(size:48),
              const SizedBox(height:14),
              Text('ПАНЕЛЬ УПРАВЛЕНИЯ',style:theme.textTheme.labelSmall?.copyWith(
                color:theme.colorScheme.secondary,letterSpacing:1.2)),
              const SizedBox(height:18),
              if(_gate==_Gate.restoring)...[
                Text('Проверяем сессию',style:theme.textTheme.titleLarge),
                const SizedBox(height:8),
                const Text('Проверяем разрешение и двухфакторную защиту на сервере.'),
              ],
              if(_gate==_Gate.login)...[
                Text('Вход администратора',style:theme.textTheme.titleLarge),
                const SizedBox(height:6),
                const Text('Только подтверждённые аккаунты с разрешением владельца и 2FA.'),
                const SizedBox(height:24),
                TextField(key:const Key('admin-email'),controller:_email,
                  enabled:!_busy,keyboardType:TextInputType.emailAddress,autocorrect:false,
                  enableSuggestions:false,decoration:_input('Email',Icons.alternate_email)),
                const SizedBox(height:12),
                TextField(key:const Key('admin-password'),controller:_password,enabled:!_busy,
                  obscureText:true,autocorrect:false,enableSuggestions:false,
                  onSubmitted:(_)=>_login(),decoration:_input('Пароль',Icons.lock_outline)),
                const SizedBox(height:18),
                FilledButton(onPressed:_busy?null:_login,child:const Text('Войти')),
              ],
              if(_gate==_Gate.mfa)...[
                Text('Двухфакторная аутентификация',style:theme.textTheme.titleLarge),
                const SizedBox(height:8),
                if(_factors.isEmpty && _enrollment==null)...[
                  const Text('Подключите приложение-аутентификатор (TOTP). Это требуется для входа в административную панель.'),
                  const SizedBox(height:18),
                  FilledButton(onPressed:_busy?null:_enroll,child:const Text('Настроить 2FA')),
                ] else ...[
                  if(_enrollment!=null)...[
                    const Text('Добавьте аккаунт вручную в приложение-аутентификатор: имя Pingr Admin, тип TOTP (по времени).'),
                    const SizedBox(height:8),
                    SelectableText(_enrollment!.secret,style:theme.textTheme.titleMedium),
                    const SizedBox(height:8),
                    const Text('Не отправляйте этот секрет другим. После подтверждения он исчезнет.'),
                  ] else if(_factors.length>1)
                    DropdownButtonFormField<String>(value:_factorId,
                      decoration:const InputDecoration(labelText:'Аутентификатор'),
                      items:_factors.map((f)=>DropdownMenuItem(value:f.id,child:Text(f.name))).toList(),
                      onChanged:_busy?null:(v)=>setState(()=>_factorId=v)),
                  const SizedBox(height:12),
                  const Text('Откройте аутентификатор и введите актуальный код.'),
                  const SizedBox(height:12),
                  TextField(key:const Key('admin-totp'),controller:_code,enabled:!_busy,
                    maxLength:6,keyboardType:TextInputType.number,
                    inputFormatters:[FilteringTextInputFormatter.digitsOnly],
                    obscureText:true,enableSuggestions:false,autocorrect:false,
                    onSubmitted:(_)=>_verify(),decoration:_input('6-значный код',Icons.pin_outlined)),
                  FilledButton(onPressed:_busy?null:_verify,child:const Text('Подтвердить')),
                ],
                TextButton(onPressed:_busy?null:()=>_exit(),child:const Text('Выйти')),
              ],
              if(_gate==_Gate.denied)...[
                const Icon(Icons.gpp_bad_outlined,size:44),
                const SizedBox(height:16),
                Text('Доступ запрещён',style:theme.textTheme.titleLarge),
                const SizedBox(height:8),
                const Text('Этот аккаунт не имеет доступа к Pingr Admin. Права выдаёт владелец проекта вне панели.'),
                const SizedBox(height:16),
                FilledButton(onPressed:_busy?null:()=>_clear(_Gate.login,null),child:const Text('Другой аккаунт')),
              ],
              if(_busy)...[const SizedBox(height:14),const LinearProgressIndicator()],
              if(_error!=null)...[const SizedBox(height:12),Text(_error!,style:TextStyle(color:theme.colorScheme.error))],
            ]),
          )));
    return Scaffold(body:DecoratedBox(
      decoration:const BoxDecoration(gradient:RadialGradient(
        center:Alignment(-.75,-.7),radius:1.15,
        colors:[Color(0xFF172F51),Color(0xFF0D141D)])),
      child:SafeArea(child:LayoutBuilder(builder:(context,bounds){
        final wide=bounds.maxWidth>=900 && _gate==_Gate.login;
        return Center(child:SingleChildScrollView(
          padding:EdgeInsets.all(wide?48:20),
          child:wide?ConstrainedBox(constraints:const BoxConstraints(maxWidth:980),
            child:Row(children:[Expanded(child:_welcome(context)),
              const SizedBox(width:64),SizedBox(width:420,child:form)]))
              :form,
        ));
      })),
    ));
  }

  @override
  Widget build(BuildContext context)=>MaterialApp(
    navigatorKey:_navigatorKey,
    debugShowCheckedModeBanner:false,title:'Pingr Admin',
    locale:const Locale('ru'),supportedLocales:const [Locale('ru'),Locale('en')],
    localizationsDelegates:GlobalMaterialLocalizations.delegates,
    theme:pingrAdminTheme(),
    // Include dialogs and audit/action screens in interaction tracking.
    builder:(context,child)=>Listener(
      onPointerDown:(_)=>_activity(),onPointerSignal:(_)=>_activity(),
      child:child??const SizedBox.shrink(),
    ),
    home:_gate==_Gate.home && _overview!=null
        ? AdminHome(api:widget.api,initial:_overview!,
            onSignOut:()=>_exit(),
            onAccessLost:(denied)=>_exit(denied:denied,message:denied?null:'Сессия истекла. Войдите заново.'))
        :Builder(builder:_gateCard),
  );
}
