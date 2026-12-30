alter table public.contracts
  add column if not exists passenger_booking_mode text not null default 'both',
  add column if not exists passenger_booking_window_hours integer not null default 48;
alter table public.contracts drop constraint if exists contracts_passenger_booking_mode_check;
alter table public.contracts add constraint contracts_passenger_booking_mode_check check (passenger_booking_mode in ('self_booking','client_allocation','both'));
alter table public.contracts drop constraint if exists contracts_passenger_booking_window_hours_check;
alter table public.contracts add constraint contracts_passenger_booking_window_hours_check check (passenger_booking_window_hours between 1 and 48);

alter table public.passengers add column if not exists email text, add column if not exists phone text, add column if not exists suspended_at timestamptz;
create unique index if not exists passengers_client_email_uidx on public.passengers(client_id,lower(email)) where email is not null and client_id is not null;
alter table public.passenger_service_entitlements add column if not exists contract_id uuid references public.contracts(id) on delete set null;
create index if not exists passenger_entitlements_contract_idx on public.passenger_service_entitlements(contract_id,passenger_id,route_id);

create table if not exists public.passenger_contract_memberships (
 id uuid primary key default gen_random_uuid(),
 operator_id uuid not null references public.operators(id) on delete cascade,
 client_id uuid not null references public.clients(id) on delete cascade,
 contract_id uuid not null references public.contracts(id) on delete cascade,
 passenger_id uuid not null references public.passengers(id) on delete cascade,
 status text not null default 'active' check(status in ('active','suspended','ended')),
 joined_at timestamptz not null default now(), ended_at timestamptz,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 unique(contract_id,passenger_id)
);
create index if not exists passenger_contract_memberships_passenger_idx on public.passenger_contract_memberships(passenger_id,status);
alter table public.passenger_contract_memberships enable row level security;
revoke all on public.passenger_contract_memberships from anon,authenticated;
grant select,insert,update,delete on public.passenger_contract_memberships to authenticated;
create policy passenger_contract_memberships_client_manage on public.passenger_contract_memberships for all to authenticated
 using(exists(select 1 from public.client_members cm where cm.client_id=passenger_contract_memberships.client_id and cm.operator_id=passenger_contract_memberships.operator_id and cm.user_id=(select auth.uid()) and cm.active and cm.role in ('client_admin','client_manager')))
 with check(exists(select 1 from public.client_members cm where cm.client_id=passenger_contract_memberships.client_id and cm.operator_id=passenger_contract_memberships.operator_id and cm.user_id=(select auth.uid()) and cm.active and cm.role in ('client_admin','client_manager'))
 and exists(select 1 from public.contracts c where c.id=passenger_contract_memberships.contract_id and c.client_id=passenger_contract_memberships.client_id and c.operator_id=passenger_contract_memberships.operator_id)
 and exists(select 1 from public.passengers p where p.id=passenger_contract_memberships.passenger_id and p.client_id=passenger_contract_memberships.client_id and p.operator_id=passenger_contract_memberships.operator_id));
create policy passenger_contract_memberships_self_read on public.passenger_contract_memberships for select to authenticated
 using(exists(select 1 from public.passenger_user_links l where l.passenger_id=passenger_contract_memberships.passenger_id and l.operator_id=passenger_contract_memberships.operator_id and l.user_id=(select auth.uid()) and l.active));
create policy passenger_contract_memberships_operator_manage on public.passenger_contract_memberships for all to authenticated
 using(operator_id in (select private.user_operator_ids())) with check(operator_id in (select private.user_operator_ids()));

create table if not exists public.contract_passenger_invites (
 id uuid primary key default gen_random_uuid(),
 operator_id uuid not null references public.operators(id) on delete cascade,
 client_id uuid not null references public.clients(id) on delete cascade,
 contract_id uuid not null references public.contracts(id) on delete cascade,
 token uuid not null default gen_random_uuid() unique,
 active boolean not null default true,
 expires_at timestamptz not null default(now()+interval '30 days'),
 use_count integer not null default 0,
 created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(), last_used_at timestamptz
);
create unique index if not exists contract_passenger_invites_one_active_idx on public.contract_passenger_invites(contract_id) where active=true;
alter table public.contract_passenger_invites enable row level security;
revoke all on public.contract_passenger_invites from anon,authenticated;
grant select,insert,update,delete on public.contract_passenger_invites to authenticated;
create policy contract_passenger_invites_client_manage on public.contract_passenger_invites for all to authenticated
 using(exists(select 1 from public.client_members cm where cm.client_id=contract_passenger_invites.client_id and cm.operator_id=contract_passenger_invites.operator_id and cm.user_id=(select auth.uid()) and cm.active and cm.role in ('client_admin','client_manager')))
 with check(exists(select 1 from public.client_members cm where cm.client_id=contract_passenger_invites.client_id and cm.operator_id=contract_passenger_invites.operator_id and cm.user_id=(select auth.uid()) and cm.active and cm.role in ('client_admin','client_manager'))
 and exists(select 1 from public.contracts c where c.id=contract_passenger_invites.contract_id and c.client_id=contract_passenger_invites.client_id and c.operator_id=contract_passenger_invites.operator_id));

create table if not exists public.client_invoices (
 id uuid primary key default gen_random_uuid(),
 operator_id uuid not null references public.operators(id) on delete cascade,
 client_id uuid not null references public.clients(id) on delete cascade,
 contract_id uuid references public.contracts(id) on delete set null,
 invoice_number text not null, description text,
 amount numeric(12,2) not null check(amount>=0), currency text not null default 'GBP',
 issue_date date not null default current_date, due_date date,
 status text not null default 'issued' check(status in ('draft','issued','part_paid','paid','overdue','void')),
 document_url text, created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 unique(operator_id,invoice_number)
);
create index if not exists client_invoices_client_date_idx on public.client_invoices(client_id,issue_date desc);
alter table public.client_invoices enable row level security;
revoke all on public.client_invoices from anon,authenticated;
grant select,insert,update,delete on public.client_invoices to authenticated;
create policy client_invoices_client_read on public.client_invoices for select to authenticated
 using(exists(select 1 from public.client_members cm where cm.client_id=client_invoices.client_id and cm.operator_id=client_invoices.operator_id and cm.user_id=(select auth.uid()) and cm.active));
create policy client_invoices_operator_manage on public.client_invoices for all to authenticated
 using(operator_id in (select private.user_operator_ids())) with check(operator_id in (select private.user_operator_ids()));

create table if not exists public.client_invoice_items (
 id uuid primary key default gen_random_uuid(), invoice_id uuid not null references public.client_invoices(id) on delete cascade,
 operator_id uuid not null references public.operators(id) on delete cascade,
 description text not null, quantity numeric(12,2) not null default 1,
 unit_amount numeric(12,2) not null default 0, line_amount numeric(12,2) not null default 0,
 created_at timestamptz not null default now()
);
alter table public.client_invoice_items enable row level security;
revoke all on public.client_invoice_items from anon,authenticated;
grant select,insert,update,delete on public.client_invoice_items to authenticated;
create policy client_invoice_items_client_read on public.client_invoice_items for select to authenticated
 using(exists(select 1 from public.client_invoices i join public.client_members cm on cm.client_id=i.client_id and cm.operator_id=i.operator_id where i.id=client_invoice_items.invoice_id and cm.user_id=(select auth.uid()) and cm.active));
create policy client_invoice_items_operator_manage on public.client_invoice_items for all to authenticated
 using(operator_id in (select private.user_operator_ids())) with check(operator_id in (select private.user_operator_ids()));

create table if not exists public.client_payments (
 id uuid primary key default gen_random_uuid(),
 operator_id uuid not null references public.operators(id) on delete cascade,
 client_id uuid not null references public.clients(id) on delete cascade,
 invoice_id uuid references public.client_invoices(id) on delete set null,
 amount numeric(12,2) not null check(amount>0), currency text not null default 'GBP',
 payment_reference text, payment_method text not null default 'bank_transfer',
 status text not null default 'submitted' check(status in ('submitted','confirmed','rejected','refunded')),
 paid_at timestamptz, created_by uuid references auth.users(id) on delete set null,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create index if not exists client_payments_client_date_idx on public.client_payments(client_id,created_at desc);
alter table public.client_payments enable row level security;
revoke all on public.client_payments from anon,authenticated;
grant select,insert,update,delete on public.client_payments to authenticated;
create policy client_payments_client_read on public.client_payments for select to authenticated
 using(exists(select 1 from public.client_members cm where cm.client_id=client_payments.client_id and cm.operator_id=client_payments.operator_id and cm.user_id=(select auth.uid()) and cm.active));
create policy client_payments_client_submit on public.client_payments for insert to authenticated
 with check(status='submitted' and created_by=(select auth.uid()) and exists(select 1 from public.client_members cm where cm.client_id=client_payments.client_id and cm.operator_id=client_payments.operator_id and cm.user_id=(select auth.uid()) and cm.active and cm.role in ('client_admin','client_manager')));
create policy client_payments_operator_manage on public.client_payments for all to authenticated
 using(operator_id in (select private.user_operator_ids())) with check(operator_id in (select private.user_operator_ids()));

create table if not exists public.client_activity_log (
 id uuid primary key default gen_random_uuid(), operator_id uuid not null references public.operators(id) on delete cascade,
 client_id uuid not null references public.clients(id) on delete cascade,
 passenger_id uuid references public.passengers(id) on delete set null,
 actor_user_id uuid references auth.users(id) on delete set null,
 action text not null, summary text not null, created_at timestamptz not null default now()
);
create index if not exists client_activity_client_date_idx on public.client_activity_log(client_id,created_at desc);
alter table public.client_activity_log enable row level security;
revoke all on public.client_activity_log from anon,authenticated;
grant select,insert,update,delete on public.client_activity_log to authenticated;
create policy client_activity_client_read on public.client_activity_log for select to authenticated
 using(exists(select 1 from public.client_members cm where cm.client_id=client_activity_log.client_id and cm.operator_id=client_activity_log.operator_id and cm.user_id=(select auth.uid()) and cm.active));
create policy client_activity_operator_manage on public.client_activity_log for all to authenticated
 using(operator_id in (select private.user_operator_ids())) with check(operator_id in (select private.user_operator_ids()));

create or replace function public.create_contract_passenger_invite(p_contract_id uuid)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_contract public.contracts%rowtype; v_token uuid;
begin
 if auth.uid() is null then raise exception 'Sign in required'; end if;
 select c.* into v_contract from public.contracts c join public.client_members cm on cm.client_id=c.client_id and cm.operator_id=c.operator_id
 where c.id=p_contract_id and cm.user_id=(select auth.uid()) and cm.active and cm.role in ('client_admin','client_manager') for update;
 if not found then raise exception 'You do not have permission to invite passengers to this contract'; end if;
 if v_contract.status<>'active' then raise exception 'Only active contracts can invite passengers'; end if;
 update public.contract_passenger_invites set active=false where contract_id=p_contract_id and active=true;
 insert into public.contract_passenger_invites(operator_id,client_id,contract_id,created_by)
 values(v_contract.operator_id,v_contract.client_id,v_contract.id,(select auth.uid())) returning token into v_token;
 return v_token;
end;
$$;
revoke all on function public.create_contract_passenger_invite(uuid) from public,anon;
grant execute on function public.create_contract_passenger_invite(uuid) to authenticated;

create or replace function public.accept_contract_passenger_invite(p_token uuid,p_first_name text,p_last_name text,p_phone text default null)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_inv public.contract_passenger_invites%rowtype; v_email text; v_passenger uuid;
begin
 if auth.uid() is null then raise exception 'Sign in before accepting this invitation'; end if;
 v_email:=lower(trim(coalesce((select auth.jwt()->>'email'),'')));
 if v_email='' then raise exception 'Your account needs a verified email address'; end if;
 if length(trim(coalesce(p_first_name,'')))<1 or length(trim(coalesce(p_last_name,'')))<1 then raise exception 'Enter your first and last name to finish registration'; end if;
 select * into v_inv from public.contract_passenger_invites where token=p_token and active=true and expires_at>now() for update;
 if not found then raise exception 'This contract invitation has expired or been withdrawn'; end if;
 if not exists(select 1 from public.contracts c where c.id=v_inv.contract_id and c.client_id=v_inv.client_id and c.operator_id=v_inv.operator_id and c.status='active') then raise exception 'This contract is not accepting passenger registrations'; end if;
 select p.id into v_passenger from public.passengers p where p.client_id=v_inv.client_id and lower(p.email)=v_email order by p.created_at limit 1 for update;
 if v_passenger is null then
  insert into public.passengers(operator_id,client_id,first_name,last_name,email,phone,status)
  values(v_inv.operator_id,v_inv.client_id,trim(p_first_name),trim(p_last_name),v_email,nullif(trim(coalesce(p_phone,'')),''),'active') returning id into v_passenger;
 else
  update public.passengers set first_name=trim(p_first_name),last_name=trim(p_last_name),phone=coalesce(nullif(trim(coalesce(p_phone,'')),''),phone)
  where id=v_passenger and status in ('active','temporary');
  if not found then raise exception 'Your passenger profile is suspended. Contact your organisation'; end if;
 end if;
 insert into public.passenger_contract_memberships(operator_id,client_id,contract_id,passenger_id,status)
 values(v_inv.operator_id,v_inv.client_id,v_inv.contract_id,v_passenger,'active')
 on conflict(contract_id,passenger_id) do update set status='active',ended_at=null,updated_at=now();
 insert into public.passenger_user_links(operator_id,passenger_id,user_id,relationship,active)
 values(v_inv.operator_id,v_passenger,(select auth.uid()),'passenger',true)
 on conflict(passenger_id,user_id) do update set active=true;
 insert into public.passenger_qr_credentials(operator_id,passenger_id)
 select v_inv.operator_id,v_passenger where not exists(select 1 from public.passenger_qr_credentials q where q.operator_id=v_inv.operator_id and q.passenger_id=v_passenger and q.active=true);
 update public.contract_passenger_invites set use_count=use_count+1,last_used_at=now() where id=v_inv.id;
 insert into public.client_activity_log(operator_id,client_id,passenger_id,actor_user_id,action,summary)
 values(v_inv.operator_id,v_inv.client_id,v_passenger,(select auth.uid()),'passenger_registered',trim(p_first_name)||' '||trim(p_last_name)||' registered through the contract invitation');
 return v_passenger;
end;
$$;
revoke all on function public.accept_contract_passenger_invite(uuid,text,text,text) from public,anon;
grant execute on function public.accept_contract_passenger_invite(uuid,text,text,text) to authenticated;

create or replace function public.client_update_contract_passenger_settings(p_contract_id uuid,p_booking_mode text,p_booking_window_hours integer default 48)
returns boolean language plpgsql security definer set search_path=''
as $$
begin
 if auth.uid() is null then raise exception 'Sign in required'; end if;
 if p_booking_mode not in ('self_booking','client_allocation','both') then raise exception 'Invalid passenger booking mode'; end if;
 if p_booking_window_hours<1 or p_booking_window_hours>48 then raise exception 'Passenger booking window must be between 1 and 48 hours'; end if;
 update public.contracts c set passenger_booking_mode=p_booking_mode,passenger_booking_window_hours=p_booking_window_hours,updated_at=now()
 where c.id=p_contract_id and exists(select 1 from public.client_members cm where cm.client_id=c.client_id and cm.operator_id=c.operator_id and cm.user_id=(select auth.uid()) and cm.active and cm.role in ('client_admin','client_manager'));
 if not found then raise exception 'Contract not found or permission denied'; end if;
 return true;
end;
$$;
revoke all on function public.client_update_contract_passenger_settings(uuid,text,integer) from public,anon;
grant execute on function public.client_update_contract_passenger_settings(uuid,text,integer) to authenticated;

create or replace function public.client_allocate_passenger_journey(
 p_client_id uuid,p_contract_id uuid,p_passenger_id uuid,p_route_id uuid,p_run_id uuid,p_service_date date,p_pickup_stop_id uuid,p_dropoff_stop_id uuid
)
returns uuid language plpgsql security definer set search_path=''
as $$
declare
 v_operator uuid; v_contract public.contracts%rowtype; v_run public.timetable_runs%rowtype;
 v_pass public.passengers%rowtype; v_setting public.service_passenger_settings%rowtype;
 v_pick_order integer; v_drop_order integer; v_capacity integer; v_count integer; v_id uuid;
 v_days text[]:=array['sun','mon','tue','wed','thu','fri','sat'];
begin
 if auth.uid() is null then raise exception 'Sign in required'; end if;
 select c.* into v_contract from public.contracts c join public.client_members cm on cm.client_id=c.client_id and cm.operator_id=c.operator_id
 where c.id=p_contract_id and c.client_id=p_client_id and cm.user_id=(select auth.uid()) and cm.active and cm.role in ('client_admin','client_manager') for update;
 if not found then raise exception 'Client contract not found or permission denied'; end if;
 if v_contract.status<>'active' then raise exception 'This contract is not active'; end if;
 if v_contract.passenger_booking_mode='self_booking' then raise exception 'This contract is configured for passenger self-booking'; end if;
 v_operator:=v_contract.operator_id;
 select * into v_pass from public.passengers where id=p_passenger_id and client_id=p_client_id and operator_id=v_operator and status in ('active','temporary');
 if not found then raise exception 'Passenger is not active on this client account'; end if;
 if not exists(select 1 from public.passenger_contract_memberships m where m.contract_id=p_contract_id and m.passenger_id=p_passenger_id and m.status='active') then raise exception 'Passenger is not linked to this contract'; end if;
 if not exists(select 1 from public.passenger_service_entitlements e where e.operator_id=v_operator and e.client_id=p_client_id and e.contract_id=p_contract_id and e.passenger_id=p_passenger_id and e.route_id=p_route_id and e.status='active' and (e.valid_from is null or e.valid_from<=p_service_date) and (e.valid_until is null or e.valid_until>=p_service_date)) then raise exception 'Passenger does not have access to this service on that date'; end if;
 if not exists(select 1 from public.routes r where r.id=p_route_id and r.client_id=p_client_id and r.operator_id=v_operator and r.active) then raise exception 'Service does not belong to this client'; end if;
 select * into v_run from public.timetable_runs r where r.id=p_run_id and r.route_id=p_route_id and r.operator_id=v_operator and r.active;
 if not found then raise exception 'Departure not found'; end if;
 if not (v_days[extract(dow from p_service_date)::integer+1]=any(v_run.service_days)) then raise exception 'This departure does not operate on the selected date'; end if;
 if p_service_date<current_date then raise exception 'Cannot allocate a journey in the past'; end if;
 select stop_order into v_pick_order from public.stops where id=p_pickup_stop_id and route_id=p_route_id and operator_id=v_operator;
 select stop_order into v_drop_order from public.stops where id=p_dropoff_stop_id and route_id=p_route_id and operator_id=v_operator;
 if v_pick_order is null or v_drop_order is null or v_pick_order>=v_drop_order then raise exception 'Choose valid pick-up and drop-off stops in route order'; end if;
 if not exists(select 1 from public.timetable_stop_times where run_id=p_run_id and stop_id=p_pickup_stop_id) or not exists(select 1 from public.timetable_stop_times where run_id=p_run_id and stop_id=p_dropoff_stop_id) then raise exception 'The selected departure does not serve both stops'; end if;
 select * into v_setting from public.service_passenger_settings where route_id=p_route_id and operator_id=v_operator and active=true;
 v_capacity:=v_setting.capacity_limit;
 if v_capacity is null then
  select v.seats into v_capacity from public.daily_service_allocations a join public.timetable_runs r on r.route_id=a.route_id and r.vehicle_label=a.vehicle_label and r.duty_block=a.duty_block join public.vehicles v on v.id=a.vehicle_id and v.operator_id=a.operator_id
  where a.operator_id=v_operator and a.route_id=p_route_id and a.service_date=p_service_date and r.id=p_run_id order by a.created_at desc limit 1;
 end if;
 if v_capacity is null or v_capacity<1 then raise exception 'Vehicle capacity is not yet configured for this departure'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_route_id::text||p_run_id::text||p_service_date::text,0));
 select count(*) into v_count from public.passenger_journey_records j where j.operator_id=v_operator and j.route_id=p_route_id and j.run_id=p_run_id and j.service_date=p_service_date and j.reservation_status in ('expected','booked') and j.attendance_status<>'no_show' and j.passenger_id<>p_passenger_id;
 if v_count>=v_capacity then raise exception 'This departure is full'; end if;
 insert into public.passenger_journey_records(operator_id,client_id,passenger_id,route_id,run_id,service_date,pickup_stop_id,dropoff_stop_id,reservation_source,reservation_status,attendance_status,funding_status)
 values(v_operator,p_client_id,p_passenger_id,p_route_id,p_run_id,p_service_date,p_pickup_stop_id,p_dropoff_stop_id,'client_allocation','booked','pending','funded')
 on conflict(operator_id,passenger_id,route_id,run_id,service_date) do update set pickup_stop_id=excluded.pickup_stop_id,dropoff_stop_id=excluded.dropoff_stop_id,reservation_source='client_allocation',reservation_status='booked',attendance_status='pending',updated_at=now()
 returning id into v_id;
 insert into public.client_activity_log(operator_id,client_id,passenger_id,actor_user_id,action,summary)
 values(v_operator,p_client_id,p_passenger_id,(select auth.uid()),'journey_allocated','Passenger allocated to '||v_run.run_label||' on '||p_service_date::text);
 return v_id;
end;
$$;
revoke all on function public.client_allocate_passenger_journey(uuid,uuid,uuid,uuid,uuid,date,uuid,uuid) from public,anon;
grant execute on function public.client_allocate_passenger_journey(uuid,uuid,uuid,uuid,uuid,date,uuid,uuid) to authenticated;

create or replace function public.enforce_passenger_booking_rules()
returns trigger language plpgsql security definer set search_path=''
as $$
declare v_pass public.passengers%rowtype; v_ent public.passenger_service_entitlements%rowtype; v_run public.timetable_runs%rowtype; v_contract public.contracts%rowtype; v_timezone text; v_departure timestamptz;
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
  end if;
  select * into v_run from public.timetable_runs where id=new.run_id and route_id=new.route_id and operator_id=new.operator_id and active=true;
  if not found then raise exception 'Departure is not active'; end if;
  select timezone into v_timezone from public.operators where id=new.operator_id;
  v_departure:=(new.service_date::timestamp+v_run.run_label::time) at time zone coalesce(v_timezone,'Europe/London');
  if now()<v_departure-interval '48 hours' then raise exception 'Passenger bookings open no earlier than 48 hours before departure'; end if;
 end if;
 return new;
end;
$$;
drop trigger if exists passenger_booking_rules on public.passenger_journey_records;
create trigger passenger_booking_rules before insert or update of passenger_id,operator_id,route_id,run_id,service_date,reservation_source on public.passenger_journey_records for each row execute function public.enforce_passenger_booking_rules();
revoke all on function public.enforce_passenger_booking_rules() from public,anon,authenticated;

create or replace function public.revoke_suspended_passenger_qr()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if new.status not in ('active','temporary') then
  update public.passenger_qr_credentials set active=false,revoked_at=coalesce(revoked_at,now()) where passenger_id=new.id and operator_id=new.operator_id and active=true;
 elsif old.status not in ('active','temporary') and new.status in ('active','temporary') then
  insert into public.passenger_qr_credentials(operator_id,passenger_id) select new.operator_id,new.id where not exists(select 1 from public.passenger_qr_credentials q where q.operator_id=new.operator_id and q.passenger_id=new.id and q.active=true);
 end if;
 return new;
end;
$$;
drop trigger if exists passenger_qr_suspension on public.passengers;
create trigger passenger_qr_suspension after update of status on public.passengers for each row when(old.status is distinct from new.status) execute function public.revoke_suspended_passenger_qr();
revoke all on function public.revoke_suspended_passenger_qr() from public,anon,authenticated;

create or replace function public.log_client_passenger_changes()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
 if old.first_name is distinct from new.first_name or old.last_name is distinct from new.last_name or old.email is distinct from new.email or old.phone is distinct from new.phone or old.status is distinct from new.status or old.notes is distinct from new.notes then
  insert into public.client_activity_log(operator_id,client_id,passenger_id,actor_user_id,action,summary)
  values(new.operator_id,new.client_id,new.id,(select auth.uid()),'passenger_updated','Passenger profile updated: '||new.first_name||' '||new.last_name||case when old.status is distinct from new.status then ' (status: '||old.status||' → '||new.status||')' else '' end);
 end if;
 return new;
end;
$$;
drop trigger if exists client_passenger_audit on public.passengers;
create trigger client_passenger_audit after update on public.passengers for each row when(old.client_id is not null and new.client_id is not null) execute function public.log_client_passenger_changes();
revoke all on function public.log_client_passenger_changes() from public,anon,authenticated;
