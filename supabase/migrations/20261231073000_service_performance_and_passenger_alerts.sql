create table if not exists public.passenger_journey_alerts (
 id uuid primary key default gen_random_uuid(),
 operator_id uuid not null references public.operators(id) on delete cascade,
 client_id uuid references public.clients(id) on delete set null,
 journey_id uuid not null references public.passenger_journey_records(id) on delete cascade,
 passenger_id uuid not null references public.passengers(id) on delete cascade,
 stop_id uuid not null references public.stops(id),
 alert_type text not null check (alert_type in ('running_late','waiting_at_stop','need_assistance')),
 late_minutes smallint,
 created_by uuid not null default auth.uid(),
 created_at timestamptz not null default now(),
 status text not null default 'active' check (status in ('active','matched','closed')),
 matched_boarded_at timestamptz,
 attributed_delay_minutes smallint,
 attribution_status text not null default 'pending' check (attribution_status in ('pending','matched','not_attributed')),
 constraint passenger_journey_alert_late_minutes_check check ((alert_type='running_late' and late_minutes between 1 and 5) or (alert_type<>'running_late' and late_minutes is null))
);
create index if not exists passenger_journey_alerts_client_created_idx on public.passenger_journey_alerts(client_id,created_at desc);
create index if not exists passenger_journey_alerts_journey_status_idx on public.passenger_journey_alerts(journey_id,status,created_at desc);
alter table public.passenger_journey_alerts enable row level security;
drop policy if exists passenger_alerts_operator_read on public.passenger_journey_alerts;
create policy passenger_alerts_operator_read on public.passenger_journey_alerts for select to authenticated using (operator_id in (select private.user_operator_ids()));
drop policy if exists passenger_alerts_client_read on public.passenger_journey_alerts;
create policy passenger_alerts_client_read on public.passenger_journey_alerts for select to authenticated using (client_id is not null and exists(select 1 from public.client_members cm where cm.client_id=passenger_journey_alerts.client_id and cm.operator_id=passenger_journey_alerts.operator_id and cm.user_id=(select auth.uid()) and cm.active));
drop policy if exists passenger_alerts_passenger_read on public.passenger_journey_alerts;
create policy passenger_alerts_passenger_read on public.passenger_journey_alerts for select to authenticated using (exists(select 1 from public.passenger_user_links l where l.passenger_id=passenger_journey_alerts.passenger_id and l.operator_id=passenger_journey_alerts.operator_id and l.user_id=(select auth.uid()) and l.active));
drop policy if exists passenger_alerts_passenger_insert on public.passenger_journey_alerts;
create policy passenger_alerts_passenger_insert on public.passenger_journey_alerts for insert to authenticated with check (created_by=(select auth.uid()) and exists(select 1 from public.passenger_user_links l where l.passenger_id=passenger_journey_alerts.passenger_id and l.operator_id=passenger_journey_alerts.operator_id and l.user_id=(select auth.uid()) and l.active) and exists(select 1 from public.passenger_journey_records j where j.id=passenger_journey_alerts.journey_id and j.passenger_id=passenger_journey_alerts.passenger_id and j.operator_id=passenger_journey_alerts.operator_id and j.client_id is not distinct from passenger_journey_alerts.client_id and j.pickup_stop_id=passenger_journey_alerts.stop_id and j.reservation_status in ('expected','booked') and j.service_date>=current_date));
drop policy if exists passenger_alerts_driver_read on public.passenger_journey_alerts;
create policy passenger_alerts_driver_read on public.passenger_journey_alerts for select to authenticated using (exists(select 1 from public.passenger_journey_records j join public.daily_service_allocations a on a.operator_id=j.operator_id and a.route_id=j.route_id and a.service_date=j.service_date join public.drivers d on d.id=a.driver_id where j.id=passenger_journey_alerts.journey_id and d.user_id=(select auth.uid()) and (j.run_id is null or exists(select 1 from public.timetable_runs r where r.id=j.run_id and r.route_id=a.route_id and r.vehicle_label=a.vehicle_label and r.duty_block=a.duty_block))));
drop policy if exists daily_allocations_client_read on public.daily_service_allocations;
create policy daily_allocations_client_read on public.daily_service_allocations for select to authenticated using (exists(select 1 from public.contract_services cs join public.contracts c on c.id=cs.contract_id and c.operator_id=cs.operator_id join public.client_members cm on cm.client_id=c.client_id and cm.operator_id=c.operator_id where cs.route_id=daily_service_allocations.route_id and cs.operator_id=daily_service_allocations.operator_id and cs.active and c.status='active' and cm.user_id=(select auth.uid()) and cm.active));
drop policy if exists daily_stop_events_client_read on public.daily_stop_events;
create policy daily_stop_events_client_read on public.daily_stop_events for select to authenticated using (exists(select 1 from public.daily_service_allocations a join public.contract_services cs on cs.route_id=a.route_id and cs.operator_id=a.operator_id and cs.active join public.contracts c on c.id=cs.contract_id and c.operator_id=cs.operator_id join public.client_members cm on cm.client_id=c.client_id and cm.operator_id=c.operator_id where a.id=daily_stop_events.allocation_id and cm.user_id=(select auth.uid()) and cm.active and c.status='active'));
create or replace function public.match_passenger_journey_delay_alert()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_alert public.passenger_journey_alerts%rowtype; v_scheduled_time time; v_arrived_at timestamptz; v_scheduled_at timestamptz; v_base_at timestamptz; v_delay integer;
begin
 if new.attendance_status is distinct from 'boarded' or old.attendance_status='boarded' or new.boarded_at is null then return new; end if;
 update public.passenger_journey_alerts set status='matched',matched_boarded_at=new.boarded_at,attribution_status='not_attributed',attributed_delay_minutes=0 where journey_id=new.id and alert_type='waiting_at_stop' and status='active';
 select * into v_alert from public.passenger_journey_alerts a where a.journey_id=new.id and a.alert_type='running_late' and a.status='active' and a.created_at<=new.boarded_at and a.created_at>=new.boarded_at-interval '90 minutes' order by a.created_at desc limit 1;
 if not found then return new; end if;
 select t.scheduled_time into v_scheduled_time from public.timetable_stop_times t where t.run_id=new.run_id and t.stop_id=coalesce(new.pickup_stop_id,new.stop_id) limit 1;
 if v_scheduled_time is null then update public.passenger_journey_alerts set status='matched',matched_boarded_at=new.boarded_at,attribution_status='not_attributed',attributed_delay_minutes=0 where id=v_alert.id; return new; end if;
 v_scheduled_at:=(new.service_date::timestamp+v_scheduled_time) at time zone 'Europe/London';
 select max(e.arrived_at) into v_arrived_at from public.daily_stop_events e join public.daily_service_allocations a on a.id=e.allocation_id where a.operator_id=new.operator_id and a.route_id=new.route_id and a.service_date=new.service_date and e.run_id=new.run_id and e.stop_id=coalesce(new.pickup_stop_id,new.stop_id);
 v_base_at:=greatest(v_scheduled_at,coalesce(v_arrived_at,v_scheduled_at));
 v_delay:=greatest(0,least(v_alert.late_minutes::integer,floor(extract(epoch from (new.boarded_at-v_base_at))/60)::integer));
 update public.passenger_journey_alerts set status='matched',matched_boarded_at=new.boarded_at,attribution_status=case when v_delay>0 then 'matched' else 'not_attributed' end,attributed_delay_minutes=v_delay where id=v_alert.id;
 return new;
end;
$$;
revoke all on function public.match_passenger_journey_delay_alert() from public,anon,authenticated;
drop trigger if exists passenger_journey_delay_alert_match on public.passenger_journey_records;
create trigger passenger_journey_delay_alert_match after update of attendance_status,boarded_at on public.passenger_journey_records for each row execute function public.match_passenger_journey_delay_alert();
grant select,insert on public.passenger_journey_alerts to authenticated;