alter table public.passenger_journey_records
 add column if not exists qr_token uuid default gen_random_uuid(),
 add column if not exists qr_issued_at timestamptz,
 add column if not exists qr_revoked_at timestamptz;
update public.passenger_journey_records set qr_token=gen_random_uuid(),qr_issued_at=coalesce(qr_issued_at,created_at,now())
where qr_token is null and reservation_status in ('expected','booked');
create unique index if not exists passenger_journey_records_qr_token_uidx on public.passenger_journey_records(qr_token) where qr_token is not null;

create or replace function public.manage_passenger_journey_qr()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if new.reservation_status in ('expected','booked') then
  if tg_op='INSERT' or (tg_op='UPDATE' and old.reservation_status in ('cancelled','absent_reported')) or new.qr_token is null then
   new.qr_token:=gen_random_uuid();new.qr_issued_at:=now();new.qr_revoked_at:=null;
  end if;
 elsif new.reservation_status in ('cancelled','absent_reported') then
  new.qr_revoked_at:=coalesce(new.qr_revoked_at,now());
 end if;
 return new;
end;
$$;
drop trigger if exists passenger_journey_qr_token on public.passenger_journey_records;
create trigger passenger_journey_qr_token before insert or update of reservation_status on public.passenger_journey_records for each row execute function public.manage_passenger_journey_qr();
revoke all on function public.manage_passenger_journey_qr() from public,anon,authenticated;

create or replace function public.validate_passenger_qr(p_token uuid,p_run_id uuid,p_stop_id uuid,p_service_date date)
returns jsonb language plpgsql security definer set search_path='public','private'
as $function$
declare
 v_driver uuid; v_alloc public.daily_service_allocations%rowtype; v_cred public.passenger_qr_credentials%rowtype;
 v_ent public.passenger_service_entitlements%rowtype; v_setting public.service_passenger_settings%rowtype;
 v_journey public.passenger_journey_records%rowtype; v_pass public.passengers%rowtype;
 v_funding text:='funded'; v_capacity integer; v_count integer; v_balance integer; v_booking_qr boolean:=false;
begin
 if auth.uid() is null then raise exception 'Sign in required'; end if;
 select id into v_driver from public.drivers where user_id=auth.uid() limit 1;
 if v_driver is null then raise exception 'Driver account not found'; end if;
 select a.* into v_alloc from public.daily_service_allocations a
 join public.timetable_runs r on r.route_id=a.route_id and r.vehicle_label=a.vehicle_label and r.duty_block=a.duty_block
 where a.driver_id=v_driver and a.service_date=p_service_date and r.id=p_run_id limit 1;
 if not found then raise exception 'This departure is not assigned to your duty'; end if;

 select * into v_journey from public.passenger_journey_records
 where qr_token=p_token and qr_revoked_at is null and operator_id=v_alloc.operator_id and run_id=p_run_id and service_date=v_alloc.service_date;
 if found then
  v_booking_qr:=true;
  select * into v_pass from public.passengers where id=v_journey.passenger_id and operator_id=v_alloc.operator_id;
  if not found or v_pass.status not in ('active','temporary') then raise exception 'Passenger account is suspended or inactive'; end if;
 else
  select * into v_cred from public.passenger_qr_credentials where token=p_token and operator_id=v_alloc.operator_id and active=true;
  if not found then raise exception 'QR pass is not recognised or has been revoked'; end if;
  select * into v_pass from public.passengers where id=v_cred.passenger_id and operator_id=v_alloc.operator_id;
  if not found or v_pass.status not in ('active','temporary') then raise exception 'Passenger account is suspended or inactive'; end if;
 end if;

 select * into v_ent from public.passenger_service_entitlements
 where passenger_id=v_pass.id and operator_id=v_alloc.operator_id and route_id=v_alloc.route_id and status='active'
 and (valid_from is null or valid_from<=v_alloc.service_date) and (valid_until is null or valid_until>=v_alloc.service_date) limit 1;
 if not found then raise exception 'Passenger is not authorised for this service'; end if;
 if not exists(select 1 from public.stops where id=p_stop_id and route_id=v_alloc.route_id and operator_id=v_alloc.operator_id) then raise exception 'Stop does not belong to this service'; end if;
 select * into v_setting from public.service_passenger_settings where route_id=v_alloc.route_id and operator_id=v_alloc.operator_id and active;

 if not v_booking_qr then
  select * into v_journey from public.passenger_journey_records
  where operator_id=v_alloc.operator_id and passenger_id=v_pass.id and route_id=v_alloc.route_id and run_id=p_run_id and service_date=v_alloc.service_date;
  if not found then
   if coalesce(v_setting.allow_over_allowance_boarding,false)=false then raise exception 'Passenger has no booking for this departure'; end if;
   insert into public.passenger_journey_records(operator_id,client_id,passenger_id,route_id,run_id,service_date,pickup_stop_id,reservation_source,reservation_status,attendance_status,funding_status)
   values(v_alloc.operator_id,v_pass.client_id,v_pass.id,v_alloc.route_id,p_run_id,v_alloc.service_date,p_stop_id,'manual','booked','pending','review_required')
   returning * into v_journey;
   v_funding:='review_required';
  end if;
 end if;

 if v_journey.reservation_status in ('cancelled','absent_reported') or v_journey.qr_revoked_at is not null then raise exception 'Passenger booking is cancelled or marked absent'; end if;
 if v_journey.pickup_stop_id is not null and v_journey.pickup_stop_id<>p_stop_id then raise exception 'Passenger is booked to board at a different stop'; end if;
 if v_journey.attendance_status='boarded' then raise exception 'Passenger has already been scanned as boarded'; end if;
 if v_setting.billing_method='prepaid_allowance' then
  select coalesce(sum(ride_delta),0) into v_balance from public.passenger_ride_ledger where operator_id=v_alloc.operator_id and passenger_id=v_pass.id;
  if v_balance<=0 then
   if not v_setting.allow_over_allowance_boarding then raise exception 'Passenger has no rides remaining'; end if;
   v_funding:='over_allowance';
   update public.passenger_journey_records set funding_status='over_allowance' where id=v_journey.id;
  end if;
 end if;
 v_capacity:=v_setting.capacity_limit;
 if v_capacity is null then select seats into v_capacity from public.vehicles where id=v_alloc.vehicle_id; end if;
 if v_capacity is not null then
  select count(*) into v_count from public.passenger_journey_records
  where route_id=v_alloc.route_id and run_id=p_run_id and service_date=v_alloc.service_date and id<>v_journey.id
  and (attendance_status='boarded' or reservation_status in ('expected','booked'));
  if v_count>=v_capacity then raise exception 'Vehicle capacity has been reached'; end if;
 end if;
 return jsonb_build_object('journey_id',v_journey.id,'passenger_id',v_pass.id,'first_name',v_pass.first_name,
 'last_name',v_pass.last_name,'external_reference',v_pass.external_reference,'funding_status',v_funding,
 'reservation_status',v_journey.reservation_status,'booking_qr',v_booking_qr);
end
$function$;
revoke all on function public.validate_passenger_qr(uuid,uuid,uuid,date) from public,anon;
grant execute on function public.validate_passenger_qr(uuid,uuid,uuid,date) to authenticated;
