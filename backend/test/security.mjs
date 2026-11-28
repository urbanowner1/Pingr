import {PGlite} from '@electric-sql/pglite';
import {readFile} from 'node:fs/promises';
import assert from 'node:assert/strict';

// Isolated PostgreSQL engine. Auth/Storage fixtures emulate Supabase's schemas;
// this never connects to a real project and creates no production accounts.
const pg = new PGlite();
await pg.exec(`
create role anon nologin; create role authenticated nologin;
create schema auth; create schema storage;
create table auth.users(id uuid primary key,email text,raw_user_meta_data jsonb);
create function auth.uid() returns uuid language sql stable as $$
 select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
grant usage on schema auth to anon,authenticated;
create table storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint);
create table storage.objects(id bigint generated always as identity primary key,bucket_id text,name text);
alter table storage.objects enable row level security;
grant usage on schema storage to anon,authenticated;
grant select,insert on storage.objects to authenticated;
grant usage on all sequences in schema storage to authenticated;
`);
await pg.exec(await readFile(new URL('../migrations/001_pingr.sql',import.meta.url),'utf8'));
const ids=[1,2,3,4].map(n=>`00000000-0000-4000-8000-${String(n).padStart(12,'0')}`);
for(let i=0;i<4;i++) await pg.query(`insert into auth.users values($1,$2,$3)`,
  [ids[i],`person${i}@test.invalid`,JSON.stringify({username:['alice','bob','eve','фыв'][i],
    display_name:['Alice','Bob','Eve','Фыв'][i],avatar_path:`preset/${i}`})]);
const scalar=async(sql,args=[])=>Object.values((await pg.query(sql,args)).rows[0])[0];
const rpc=async(name,args=[],placeholders=args.map((_,i)=>`$${i+1}`).join(','))=>
  scalar(`select public.pingr_${name}(${placeholders})`,args);
const asUser=async(i)=>{
  await pg.exec('reset role');
  await pg.query("select set_config('request.jwt.claim.sub',$1,false)",[ids[i]]);
  await pg.exec('set role authenticated');
};
const rejects=async(fn,pattern)=>{
  await assert.rejects(fn,pattern);
};
await pg.exec('set role anon');
assert.equal(await rpc('version'),1);
await rejects(()=>rpc('chats'),/permission denied/);
await rejects(()=>pg.query('select * from pingr_private.messages'),/permission denied/);
await asUser(0);
const self=(await rpc('chats'))[0];
assert.equal(self.is_self,1);
assert.equal(self.title,'Избранное');
const chat=await rpc('direct',[2]);
assert.equal(await rpc('direct',[2]),chat);
const nonce='10000000-0000-4000-8000-000000000001';
const msg=await rpc('send',[chat,'hello',nonce]);
assert.equal(await rpc('send',[chat,'retry',nonce]),msg);
await rpc('send',[self.id,'private note','10000000-0000-4000-8000-000000000002']);
assert.equal((await rpc('messages',[chat])).length,1);
assert.equal((await rpc('messages',[chat]))[0].is_read,0);
await pg.query(`insert into storage.objects(bucket_id,name) values('pingr-files',$1)`,[`${chat}/${ids[0]}/${nonce}/note.txt`]);
await rejects(()=>pg.query(`insert into storage.objects(bucket_id,name) values('pingr-files',$1)`,[`${chat}/${ids[1]}/${nonce}/spoof.txt`]),/row-level security/);
await rejects(()=>pg.query('select * from pingr_private.messages'),/permission denied/);
await rejects(()=>pg.query('select pingr_private.actor()'),/permission denied/);
await asUser(1);
assert.equal((await rpc('messages',[chat]))[0].is_read,1);
assert.equal((await pg.query('select * from storage.objects')).rows.length,1);
await rejects(()=>rpc('messages',[self.id]),/Диалог недоступен/);
await rpc('react',[chat,msg,'❤️']);
assert.equal((await rpc('messages',[chat]))[0].reactions,'❤️');
await rpc('react',[chat,msg,'❤️']);
assert.equal((await rpc('messages',[chat]))[0].reactions,null);
await rpc('save_preferences',[{mode:'dark'}]);
assert.deepEqual(await rpc('preferences'),{mode:'dark'});
await rpc('presence',['20000000-0000-4000-8000-000000000001',true,chat]);
await asUser(0);
assert.equal((await rpc('presence',['20000000-0000-4000-8000-000000000002',true]))[0].typing_chat,chat);
assert.deepEqual(await rpc('preferences'),{});
assert.equal((await rpc('chats',['hello'])).length,1);
assert.equal((await rpc('people',['фыв']))[0].username,'фыв');
assert.equal((await rpc('people',['bob']))[0].email,'');
assert.equal((await rpc('people',['bo'])).length,0);
const other=await rpc('direct',[4]);
await rejects(()=>rpc('send',[other,'bad quote','10000000-0000-4000-8000-000000000003',null,msg]),/Цитата недоступна/);
await asUser(2);
await rejects(()=>rpc('messages',[chat]),/Диалог недоступен/);
await rejects(()=>rpc('send',[chat,'intrusion','10000000-0000-4000-8000-000000000004']),/Диалог недоступен/);
await rejects(()=>rpc('react',[chat,msg,'😂']),/Сообщение недоступно/);
await rejects(()=>rpc('presence',['20000000-0000-4000-8000-000000000003',true,chat]),/Диалог недоступен/);
assert.equal((await pg.query('select * from storage.objects')).rows.length,0);
await rejects(()=>pg.query(`insert into storage.objects(bucket_id,name) values('pingr-files',$1)`,[`${chat}/${ids[2]}/${nonce}/intrusion.txt`]),/row-level security/);
assert.deepEqual(await rpc('presence',['20000000-0000-4000-8000-000000000003',true]),[]);
await pg.exec('reset role');
assert.equal(await scalar('select count(*)::int from pingr_private.messages where chat_id=$1',[chat]),1);
console.log('PASS: anonymous denial, Cyrillic signup, Saved Messages, membership, private files, cross-chat quotes, idempotent send, reads, reactions, private preferences, scoped presence and search.');
await pg.close();
