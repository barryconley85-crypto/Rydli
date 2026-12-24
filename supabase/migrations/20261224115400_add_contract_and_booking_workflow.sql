create table if not exists public.contracts (
 id uuid primary key default gen_random_uuid(), operator_id uuid not null references public.operators(id) on delete cascade,
 client_id uuid not null references public.clients(id), contract_reference text not null, name text not null,
 contract_type text not null default 'corporate' check (contract_type in ('school','corporate','public_sector','other')),
 status text not null default 'draft' check (status in ('draft','active','suspended','completed','cancelled')),
 start_date date, end_date date, billing_basis text not null default 'per_service' check (billing_basis in ('per_service','per_day','per_vehicle_per_day','monthly','fixed')),
 rate_amount numeric(12,2), currency text not null default 'GBP', notes text, created_at timestamptz not null default now(), updated_at timestamptz not null default now(), unique(operator_id,contract_reference)
);
create table if not exists public.contract_services (
 id uuid primary key default gen_random_uuid(), operator_id uuid not null references public.operators(id) on delete cascade,
 contract_id uuid not null references public.contracts(id) on delete cascade, route_id uuid references public.routes(id) on delete set null,
 service_name text not null, pickup_description text, destination_description text, start_time time, end_time time,
 operating_days text[] not null default array['mon','tue','wed','thu','fri'], passenger_count integer not null default 0 check(passenger_count>=0),
 vehicle_type text, minimum_seats integer, accessibility_requirements text, active boolean not null default true,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
alter table public.jobs add column if not exists booking_reference text, add column if not exists contract_id uuid references public.contracts(id) on delete set null,
 add column if not exists contract_service_id uuid references public.contract_services(id) on delete set null,
 add column if not exists booking_type text not null default 'private_hire' check (booking_type in ('private_hire','contract_service','school_trip','shuttle','other')),
 add column if not exists pickup_address text, add column if not exists destination_address text,
 add column if not exists passenger_count integer not null default 0 check(passenger_count>=0),
 add column if not exists quoted_price numeric(12,2), add column if not exists customer_reference text;
create unique index if not exists jobs_operator_booking_reference_uidx on public.jobs(operator_id,booking_reference) where booking_reference is not null;
alter table public.contracts enable row level security; alter table public.contract_services enable row level security;
create policy tenant_member_access on public.contracts for all to authenticated using (operator_id in (select private.user_operator_ids())) with check (operator_id in (select private.user_operator_ids()));
create policy tenant_member_access on public.contract_services for all to authenticated using (operator_id in (select private.user_operator_ids())) with check (operator_id in (select private.user_operator_ids()));
grant select,insert,update,delete on public.contracts,public.contract_services to authenticated;