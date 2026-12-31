import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:pingr_admin/admin_api.dart';
import 'package:pingr_admin/supabase_admin_api.dart';

String jwtPart(Map<String,Object?> value)=>base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=','');

void main(){
  test('Pinned GoTrue sends authenticated TOTP enrollment with explicit issuer',() async{
    final user=<String,Object?>{
      'id':'00000000-0000-4000-8000-000000000001',
      'aud':'authenticated','role':'authenticated',
      'email':'synthetic@example.test','email_confirmed_at':'2026-01-01T00:00:00Z',
      'created_at':'2026-01-01T00:00:00Z','updated_at':'2026-01-01T00:00:00Z',
      'app_metadata':<String,Object?>{},'user_metadata':<String,Object?>{},'factors':[],
    };
    final now=DateTime.now().millisecondsSinceEpoch~/1000;
    final token='${jwtPart({'alg':'HS256','typ':'JWT'})}.${jwtPart({
      'sub':user['id'],'aud':'authenticated','role':'authenticated','aal':'aal1',
      'iat':now,'exp':now+3600,
    })}.synthetic-signature';
    int enrollments=0;
    bool disabled=false;
    http.Response reply(Object value,{int status=200})=>http.Response(
      jsonEncode(value),status,headers:{'content-type':'application/json'});
    final transport=MockClient((request) async{
      expect(request.url.host,'synthetic.supabase.co');
      final path=request.url.path;
      if(path=='/auth/v1/token'){
        return reply({'access_token':token,'token_type':'bearer','expires_in':3600,
          'refresh_token':'synthetic-refresh','user':user});
      }
      expect(request.headers.values,contains('Bearer $token'));
      if(path=='/auth/v1/user') return reply(user);
      if(path=='/auth/v1/factors'){
        enrollments++;
        expect(request.method,'POST');
        final data=jsonDecode(request.body) as Map;
        expect(data['factor_type'],'totp');
        expect(data['issuer'],'Pingr Admin');
        if(disabled) return reply({
          'code':422,
          'error_code':'mfa_totp_enroll_not_enabled',
          'msg':'synthetic raw response must not be shown',
        },status:422);
        return reply({'id':'synthetic-factor','type':'totp','totp':{
          'qr_code':'<svg/>','secret':'TESTONLYSECRET','uri':'otpauth://totp/test',
        }});
      }
      fail('Unexpected mocked endpoint');
    });
    final client=SupabaseClient('https://synthetic.supabase.co','sb_publishable_fake',
      httpClient:transport,authOptions:const AuthClientOptions(autoRefreshToken:false));
    addTearDown(()=>client.dispose());
    // Authenticate only against the synthetic MockClient. AdminApi's
    // allowlist and AAL2 gate are covered by the existing widget tests.
    await client.auth.signInWithPassword(email:'synthetic@example.test',password:'synthetic-password');
    final enrollment=await enrollPingrTotp(client.auth);
    expect(enrollment.id,'synthetic-factor');
    expect(enrollment.totp?.secret,'TESTONLYSECRET');
    expect(enrollments,1);

    disabled=true;
    Future<void> failedEnrollment() async {
      try {await enrollPingrTotp(client.auth);}
      catch(error) {throw mfaFailure(error,verifying:false);}
    }
    await expectLater(failedEnrollment(),throwsA(
      isA<AdminFailure>().having((e)=>e.message,'safe reason',contains('[MFA-ENROLL-DISABLED]'))
        .having((e)=>e.message,'no raw server text',isNot(contains('synthetic raw response')))));
    expect(enrollments,2);
  });

  test('MFA diagnostics never echo raw SDK messages, values or unknown codes',(){
    final failure=mfaFailure(const AuthException('sensitive raw data',statusCode:'422',code:'unknown-sensitive-code'),verifying:false);
    expect(failure,isA<AdminFailure>());
    final text=safeMessage(failure);
    expect(text,contains('422'));
    expect(text,isNot(contains('sensitive')));
    expect(safeMessage(mfaFailure(ArgumentError('secret'),verifying:false)),contains('[MFA-CLIENT]'));
    expect(safeMessage(mfaFailure(AuthRetryableFetchException(message:'secret'),verifying:false)),contains('[MFA-NET]'));
  });
}
