-- Bootstrap: one-time setup to allow applying migrations over PostgREST RPC.
-- Run this ONCE in the Supabase SQL Editor. Afterwards migrations can be applied
-- with the service_role key via POST /rest/v1/rpc/exec_sql { "sql": "..." }.
begin;

create or replace function public.exec_sql(sql text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result jsonb;
begin
  execute sql;
  v_result := jsonb_build_object('ok', true);
  return v_result;
end $$;

revoke all on function public.exec_sql(text) from public, anon, authenticated;
grant execute on function public.exec_sql(text) to service_role;

notify pgrst, 'reload schema';
commit;
