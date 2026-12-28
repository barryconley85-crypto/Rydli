import React from 'react';
import { MapPin, BusFront, Clock3, Bell, Navigation, ShieldCheck } from 'lucide-react';

/**
 * Passenger-facing live tracking view.
 * ETA is supplied by the live routing service in production. Demo values below
 * are clearly labelled and must never be presented as a live vehicle estimate.
 */
export default function PassengerTracking({ journey = {
  routeName: 'Northfield Academy Shuttle',
  stopName: 'Solihull, High Street',
  etaMinutes: 6,
  scheduledTime: '08:12',
  vehicle: 'YX24 RYL',
  driver: 'Sarah',
  status: 'Approaching your stop',
  isDemo: true
} }) {
  const { routeName, stopName, etaMinutes, scheduledTime, vehicle, driver, status, isDemo } = journey;
  return <main className="passenger-track">
    <header className="pt-header"><div className="pt-brand"><img src="/rydli-brand.svg" alt="Rydli" /></div><button aria-label="Notifications"><Bell size={19}/></button></header>
    <section className="pt-journey"><small>YOUR UPCOMING JOURNEY</small><h1>{routeName}</h1><p>We’ll let you know when your vehicle is getting close.</p></section>
    {isDemo && <div className="pt-demo">DEMO TRACKING · Sample location and ETA</div>}
    <section className="pt-map" aria-label="Map preview">
      <div className="pt-road road-one"/><div className="pt-road road-two"/><div className="pt-road road-three"/>
      <div className="pt-route-line"/>
      <div className="pt-stop"><MapPin size={18}/></div>
      <div className="pt-bus"><BusFront size={21}/></div>
      <div className="pt-map-label">Vehicle location</div>
      <div className="pt-map-stop">{stopName}</div>
    </section>
    <section className="pt-eta"><div><small>ESTIMATED ARRIVAL AT YOUR STOP</small><div className="pt-count">{etaMinutes}<span> min</span></div><b>{status}</b></div><div className="pt-clock"><Clock3 size={21}/><span>Scheduled<br/><b>{scheduledTime}</b></span></div></section>
    <section className="pt-details"><div><span className="pt-detail-icon"><BusFront size={18}/></span><div><small>Your vehicle</small><b>{vehicle}</b></div></div><div><span className="pt-detail-icon"><Navigation size={18}/></span><div><small>Driver</small><b>{driver}</b></div></div><div><span className="pt-detail-icon"><MapPin size={18}/></span><div><small>Your stop</small><b>{stopName}</b></div></div></section>
    <div className="pt-note"><ShieldCheck size={17}/><span>Arrival times update as the vehicle moves. Please be ready at your stop a few minutes early.</span></div>
  </main>;
}
