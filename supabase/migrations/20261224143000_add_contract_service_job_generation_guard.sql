create unique index if not exists jobs_contract_service_date_uidx
on public.jobs(operator_id, contract_service_id, service_date)
where contract_service_id is not null and booking_type = 'contract_service';
