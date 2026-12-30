drop policy if exists routes_client_contract_service_read on public.routes;
create policy routes_client_contract_service_read on public.routes for select to authenticated
using(exists(select 1 from public.contract_services cs join public.contracts c on c.id=cs.contract_id and c.operator_id=cs.operator_id join public.client_members cm on cm.client_id=c.client_id and cm.operator_id=c.operator_id where cs.route_id=routes.id and cs.operator_id=routes.operator_id and cs.active and c.status='active' and cm.user_id=(select auth.uid()) and cm.active));
drop policy if exists stops_client_contract_service_read on public.stops;
create policy stops_client_contract_service_read on public.stops for select to authenticated
using(exists(select 1 from public.contract_services cs join public.contracts c on c.id=cs.contract_id and c.operator_id=cs.operator_id join public.client_members cm on cm.client_id=c.client_id and cm.operator_id=c.operator_id where cs.route_id=stops.route_id and cs.operator_id=stops.operator_id and cs.active and c.status='active' and cm.user_id=(select auth.uid()) and cm.active));
drop policy if exists timetable_runs_client_contract_service_read on public.timetable_runs;
create policy timetable_runs_client_contract_service_read on public.timetable_runs for select to authenticated
using(exists(select 1 from public.contract_services cs join public.contracts c on c.id=cs.contract_id and c.operator_id=cs.operator_id join public.client_members cm on cm.client_id=c.client_id and cm.operator_id=c.operator_id where cs.route_id=timetable_runs.route_id and cs.operator_id=timetable_runs.operator_id and cs.active and c.status='active' and cm.user_id=(select auth.uid()) and cm.active));

drop policy if exists client_entitlement_manage on public.passenger_service_entitlements;
create policy client_entitlement_manage on public.passenger_service_entitlements for all to authenticated
using(client_id is not null and exists(select 1 from public.client_members cm where cm.client_id=passenger_service_entitlements.client_id and cm.operator_id=passenger_service_entitlements.operator_id and cm.user_id=(select auth.uid()) and cm.active and cm.role in ('client_admin','client_manager')))
with check(client_id is not null and exists(select 1 from public.client_members cm where cm.client_id=passenger_service_entitlements.client_id and cm.operator_id=passenger_service_entitlements.operator_id and cm.user_id=(select auth.uid()) and cm.active and cm.role in ('client_admin','client_manager'))
and exists(select 1 from public.passengers p where p.id=passenger_service_entitlements.passenger_id and p.client_id=passenger_service_entitlements.client_id and p.operator_id=passenger_service_entitlements.operator_id)
and exists(select 1 from public.routes r where r.id=passenger_service_entitlements.route_id and r.operator_id=passenger_service_entitlements.operator_id and (r.client_id=passenger_service_entitlements.client_id or exists(select 1 from public.contract_services cs join public.contracts c on c.id=cs.contract_id where cs.route_id=r.id and cs.contract_id=passenger_service_entitlements.contract_id and cs.operator_id=r.operator_id and c.client_id=passenger_service_entitlements.client_id and c.operator_id=passenger_service_entitlements.operator_id and cs.active))));

do $$
declare v_def text; v_old text; v_new text;
begin
 v_old:='if not exists(select 1 from public.routes r where r.id=p_route_id and r.client_id=p_client_id and r.operator_id=v_operator and r.active) then';
 v_new:='if not exists(select 1 from public.routes r where r.id=p_route_id and r.operator_id=v_operator and r.active and (r.client_id=p_client_id or exists(select 1 from public.contract_services cs where cs.route_id=r.id and cs.contract_id=p_contract_id and cs.operator_id=v_operator and cs.active))) then';
 select pg_get_functiondef('public.client_allocate_passenger_journey(uuid,uuid,uuid,uuid,uuid,date,uuid,uuid)'::regprocedure) into v_def;
 if position(v_old in v_def)=0 then raise exception 'Could not locate client allocation route access check'; end if;
 execute replace(v_def,v_old,v_new);
end;
$$;

create schema if not exists private;
create or replace function private.recalculate_contract_route_booking_mode(p_operator_id uuid,p_route_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
declare v_mode text; v_window integer;
begin
 select case when bool_or(c.passenger_booking_mode in ('self_booking','both')) then 'flexible_self_booking' else 'regular_scheduled' end,coalesce(min(c.passenger_booking_window_hours),48)
 into v_mode,v_window
 from public.contract_services cs join public.contracts c on c.id=cs.contract_id and c.operator_id=cs.operator_id
 where cs.operator_id=p_operator_id and cs.route_id=p_route_id and cs.active and c.status='active';
 if v_mode is null then return; end if;
 insert into public.service_passenger_settings(operator_id,route_id,booking_mode,billing_method,booking_window_hours,booking_close_minutes,absence_cutoff_minutes,allow_over_allowance_boarding,require_qr,active)
 values(p_operator_id,p_route_id,v_mode,'contract_funded',v_window,5,60,true,false,true)
 on conflict(operator_id,route_id) do update set booking_mode=excluded.booking_mode,booking_window_hours=excluded.booking_window_hours,active=true,updated_at=now();
end;
$$;
revoke all on function private.recalculate_contract_route_booking_mode(uuid,uuid) from public,anon,authenticated;

create or replace function public.recalculate_contract_service_booking_mode()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if tg_op='DELETE' then
  if old.route_id is not null then perform private.recalculate_contract_route_booking_mode(old.operator_id,old.route_id); end if;
  return old;
 end if;
 if tg_op='UPDATE' and old.route_id is not null and (old.route_id is distinct from new.route_id or old.operator_id is distinct from new.operator_id or old.active is distinct from new.active) then
  perform private.recalculate_contract_route_booking_mode(old.operator_id,old.route_id);
 end if;
 if new.route_id is not null then perform private.recalculate_contract_route_booking_mode(new.operator_id,new.route_id); end if;
 return new;
end;
$$;
drop trigger if exists contract_service_booking_mode_recalc on public.contract_services;
create trigger contract_service_booking_mode_recalc after insert or update or delete on public.contract_services for each row execute function public.recalculate_contract_service_booking_mode();
revoke all on function public.recalculate_contract_service_booking_mode() from public,anon,authenticated;

create or replace function public.recalculate_contract_booking_mode_on_contract_update()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_route record;
begin
 for v_route in select distinct cs.route_id from public.contract_services cs where cs.contract_id=new.id and cs.operator_id=new.operator_id and cs.route_id is not null and cs.active loop
  perform private.recalculate_contract_route_booking_mode(new.operator_id,v_route.route_id);
 end loop;
 return new;
end;
$$;
drop trigger if exists contract_booking_mode_recalc on public.contracts;
create trigger contract_booking_mode_recalc after update of passenger_booking_mode,passenger_booking_window_hours,status on public.contracts for each row execute function public.recalculate_contract_booking_mode_on_contract_update();
revoke all on function public.recalculate_contract_booking_mode_on_contract_update() from public,anon,authenticated;

do $$
declare v_route record;
begin
 for v_route in select distinct cs.operator_id,cs.route_id from public.contract_services cs join public.contracts c on c.id=cs.contract_id and c.operator_id=cs.operator_id where cs.route_id is not null and cs.active and c.status='active' loop
  perform private.recalculate_contract_route_booking_mode(v_route.operator_id,v_route.route_id);
 end loop;
end;
$$;
