create or replace function public.enforce_passenger_booking_rules()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_pass public.passengers%rowtype; v_ent public.passenger_service_entitlements%rowtype; v_run public.timetable_runs%rowtype; v_contract public.contracts%rowtype; v_timezone text; v_departure timestamptz; v_window integer:=48;
begin
 select * into v_pass from public.passengers where id=new.passenger_id and operator_id=new.operator_id;
 if not found or v_pass.status not in ('active','temporary') then raise exception 'Passenger account is suspended or inactive'; end if;
 if new.reservation_source='self_booking' then
  select * into v_ent from public.passenger_service_entitlements e where e.operator_id=new.operator_id and e.passenger_id=new.passenger_id and e.route_id=new.route_id and e.status='active' and (e.valid_from is null or e.valid_from<=new.service_date) and (e.valid_until is null or e.valid_until>=new.service_date) order by case when e.contract_id is null then 1 else 0 end limit 1;
  if not found then raise exception 'Passenger does not have an active service entitlement'; end if;
  if v_ent.contract_id is not null then
   select c.* into v_contract from public.contracts c join public.passenger_contract_memberships m on m.contract_id=c.id and m.passenger_id=new.passenger_id and m.status='active' where c.id=v_ent.contract_id and c.status='active';
   if not found then raise exception 'Passenger contract access is suspended'; end if;
   if v_contract.passenger_booking_mode='client_allocation' then raise exception 'This contract only allows client-managed allocations'; end if;
   v_window:=least(48,coalesce(v_contract.passenger_booking_window_hours,48));
  end if;
  select * into v_run from public.timetable_runs where id=new.run_id and route_id=new.route_id and operator_id=new.operator_id and active=true;
  if not found then raise exception 'Departure is not active'; end if;
  select timezone into v_timezone from public.operators where id=new.operator_id;
  v_departure:=(new.service_date::timestamp+v_run.run_label::time) at time zone coalesce(v_timezone,'Europe/London');
  if now()<v_departure-make_interval(hours=>v_window) then raise exception 'Passenger bookings open no earlier than % hours before departure',v_window; end if;
 end if;
 return new;
end;
$$;
revoke all on function public.enforce_passenger_booking_rules() from public,anon,authenticated;
