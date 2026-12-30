alter table public.passengers drop constraint if exists passengers_status_check;
alter table public.passengers add constraint passengers_status_check check(status=any(array['active','inactive','waitlisted','suspended','temporary']::text[]));
alter table public.passenger_journey_records drop constraint if exists passenger_journey_records_reservation_source_check;
alter table public.passenger_journey_records add constraint passenger_journey_records_reservation_source_check check(reservation_source=any(array['recurring','term_pass','self_booking','client_booking','client_allocation','temporary','manual']::text[]));
create or replace function public.accept_contract_passenger_invite(p_token uuid,p_first_name text default null,p_last_name text default null,p_phone text default null)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_inv public.contract_passenger_invites%rowtype; v_email text; v_passenger uuid; v_first text; v_last text;
begin
 if auth.uid() is null then raise exception 'Sign in before accepting this invitation'; end if;
 v_email:=lower(trim(coalesce((select auth.jwt()->>'email'),'')));
 if v_email='' then raise exception 'Your account needs a verified email address'; end if;
 select * into v_inv from public.contract_passenger_invites where token=p_token and active=true and expires_at>now() for update;
 if not found then raise exception 'This contract invitation has expired or been withdrawn'; end if;
 if not exists(select 1 from public.contracts c where c.id=v_inv.contract_id and c.client_id=v_inv.client_id and c.operator_id=v_inv.operator_id and c.status='active') then raise exception 'This contract is not accepting passenger registrations'; end if;
 select p.id into v_passenger from public.passengers p where p.client_id=v_inv.client_id and lower(coalesce(p.email,p.guardian_email))=v_email order by p.created_at limit 1 for update;
 if v_passenger is null then
  v_first:=nullif(trim(coalesce(p_first_name,'')),'');v_last:=nullif(trim(coalesce(p_last_name,'')),'');
  if v_first is null or v_last is null then
   select p.first_name,p.last_name into v_first,v_last from public.passenger_user_links l join public.passengers p on p.id=l.passenger_id and p.operator_id=l.operator_id
   where l.user_id=(select auth.uid()) and l.active and p.status in ('active','temporary') order by p.created_at limit 1;
  end if;
  if v_first is null or v_last is null then raise exception 'Enter your first and last name to finish registration'; end if;
  insert into public.passengers(operator_id,client_id,first_name,last_name,email,phone,status)
  values(v_inv.operator_id,v_inv.client_id,v_first,v_last,v_email,nullif(trim(coalesce(p_phone,'')),''),'active') returning id into v_passenger;
 else
  update public.passengers set first_name=coalesce(nullif(trim(coalesce(p_first_name,'')),''),first_name),last_name=coalesce(nullif(trim(coalesce(p_last_name,'')),''),last_name),email=coalesce(email,v_email),phone=coalesce(nullif(trim(coalesce(p_phone,'')),''),phone)
  where id=v_passenger and status in ('active','temporary');
  if not found then raise exception 'Your passenger profile is suspended. Contact your organisation'; end if;
 end if;
 insert into public.passenger_contract_memberships(operator_id,client_id,contract_id,passenger_id,status)
 values(v_inv.operator_id,v_inv.client_id,v_inv.contract_id,v_passenger,'active') on conflict(contract_id,passenger_id) do update set status='active',ended_at=null,updated_at=now();
 insert into public.passenger_user_links(operator_id,passenger_id,user_id,relationship,active)
 values(v_inv.operator_id,v_passenger,(select auth.uid()),'passenger',true) on conflict(passenger_id,user_id) do update set active=true;
 insert into public.passenger_qr_credentials(operator_id,passenger_id)
 select v_inv.operator_id,v_passenger where not exists(select 1 from public.passenger_qr_credentials q where q.operator_id=v_inv.operator_id and q.passenger_id=v_passenger and q.active=true);
 update public.contract_passenger_invites set use_count=use_count+1,last_used_at=now() where id=v_inv.id;
 insert into public.client_activity_log(operator_id,client_id,passenger_id,actor_user_id,action,summary)
 values(v_inv.operator_id,v_inv.client_id,v_passenger,(select auth.uid()),'passenger_registered','Passenger account linked to contract');
 return v_passenger;
end;
$$;
revoke all on function public.accept_contract_passenger_invite(uuid,text,text,text) from public,anon;
grant execute on function public.accept_contract_passenger_invite(uuid,text,text,text) to authenticated;
