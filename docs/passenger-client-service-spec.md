# Rydli Passenger, Client and Service Management Specification

## Purpose
One centrally maintained, multi-tenant Rydli platform with separate operator workspaces and one passenger experience. Every passenger sees only services for which they have an active entitlement. Access control must be enforced by Supabase RLS, not by UI filtering alone.

## Core model
Keep four concepts separate:
1. **Entitlement**: permission to use a service.
2. **Reservation**: a journey the passenger is expected to make.
3. **Attendance**: whether they actually boarded, were absent, or were a no-show.
4. **Payment**: who is liable and how the journey is charged.

A passenger may be entitled to travel while having no prepaid rides remaining. Service policy may permit boarding, but the journey must be recorded as an unfunded/over-allowance journey and reported to the responsible client or account holder.

## Service booking modes
Each service is configured independently:
- **Regular scheduled**: recurring expected passenger list on operating days. No daily booking required. Passenger/parent/client can report an absence before the configured cut-off.
- **Flexible self-booking**: passenger books each departure separately. Default proposed booking window is 48 hours before departure, closing 5 minutes before pickup.
- **Temporary**: entitlement has a start and end date, and inherits the service's scheduled or booking behaviour.
- **Prepaid/funded**: journey allowance or funded account. Allow-overrun policy is configurable; when allowed, boarding proceeds and the overrun is flagged for client/customer review.

## Billing methods, independent of booking mode
- Fixed term/monthly
- Per journey
- Prepaid allowance
- Contract funded

Unused term reservations may remain chargeable where the client contract says so. Actual boarding is not automatically equivalent to billability. Contract charging rules determine the charge basis.

## Passenger and client workflows
- Operator/client loads or approves passenger records and service entitlements.
- Passenger/parent registers once and links to approved passenger record(s), by invitation or verified organisation process.
- One login can cover multiple authorised services and organisations.
- Client users can manage permitted passenger lists, term reservations, temporary access, and absences.
- Passenger portal shows only authorised services and the actions allowed by that service's configuration.
- Service-specific spreadsheet import uses a standard template, but validates all IDs, service/version, stops, dates, duplicates and capacity against the database. Spreadsheet protection is convenience only, not security.

## Driver workflow
- Manifest distinguishes expected, absent, boarded and no-show.
- QR scan validates passenger, service, departure, entitlement and booking/expected status.
- Driver can use a secure passenger-list/search fallback.
- Duplicate scans are blocked.
- If service policy permits, an over-allowance passenger can board; driver sees a clear warning, and the journey is logged as unfunded.
- Unregistered/unauthorised boarding is an exception, not a silent entitlement grant.
- Offline events must sync safely and avoid duplicates.

## Client alerts and reporting
- Over-allowance / unfunded journeys identify passenger, service, departure, date, boarding time and account owner.
- Report term reservations vs absences vs boarded vs no-shows.
- Report non-booked riders, capacity, utilisation, unused reservations and client-specific daily attendance.
- Alerts must be actionable and auditable.

## Build order
1. Database model and RLS foundation.
2. Operator service configuration UI.
3. Client portal and client membership provisioning.
4. Passenger registration and portal.
5. Driver manifest integration, QR validation and offline-safe event handling.
6. Alerts, reporting and billing rules.
7. Spreadsheet import/export and wallet pass integrations.

## Safety and migration rules
- Preserve existing operator and driver workflows.
- Do not grant passenger/client access through a public registration link alone.
- Never trust client-supplied service, stop, run or passenger IDs without server-side validation.
- Do not assume route/timetable data is consistent: verify direction, run, stop times, capacity and date validity before enabling booking.
- Treat the RL1 route-direction mismatch and missing RL2/PM timetable data as data-quality issues to resolve before enabling live passenger bookings.
