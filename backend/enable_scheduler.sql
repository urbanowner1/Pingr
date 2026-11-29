-- Run as postgres after 003. Delivery is server-side even when clients are closed.
create extension if not exists pg_cron with schema pg_catalog;
do $$ begin
 if not exists(select 1 from cron.job where jobname='pingr-deliver-scheduled') then
 perform cron.schedule('pingr-deliver-scheduled','* * * * *','select pingr_private.deliver_due()');
 end if;
end $$;
