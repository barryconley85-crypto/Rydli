import React,{useEffect,useRef,useState} from 'react';
import L from 'leaflet';
import 'leaflet/dist/leaflet.css';

function instruction(step){
 const m=step.maneuver||{},type=m.type||'continue',modifier=m.modifier||'';
 const words={depart:'Start',arrive:'Arrive at destination',turn:'Turn','new name':'Continue',merge:'Merge','on ramp':'Take the ramp','off ramp':'Take the exit',fork:'Keep','end of road':'At the end of the road',roundabout:'At the roundabout',rotary:'At the roundabout','roundabout turn':'At the roundabout','exit roundabout':'Exit the roundabout',notification:'Continue'};
 let text=words[type]||'Continue';
 if(modifier)text+=' '+modifier.replaceAll('_',' ');
 if(m.exit)text+=' and take exit '+m.exit;
 const road=step.name||step.ref;
 if(road)text+=' onto '+road;
 return text;
}
export default function DriverRouteMap({stops=[],position=null,vehicle=null,navigationTarget=null,onCloseNavigation=()=>{}}){
 const node=useRef(null),mapRef=useRef(null),routeRef=useRef(null),driverRef=useRef(null),stopMarkersRef=useRef(null),lastRouteOrigin=useRef(null);
 const [routeState,setRouteState]=useState('Route overview'),[steps,setSteps]=useState([]),[stepIndex,setStepIndex]=useState(0),[distance,setDistance]=useState(null),[duration,setDuration]=useState(null),[navError,setNavError]=useState('');
 const valid=stops.filter(s=>s.latitude!=null&&s.longitude!=null&&Number.isFinite(Number(s.latitude))&&Number.isFinite(Number(s.longitude)));
 useEffect(()=>{if(!node.current||mapRef.current)return;const map=L.map(node.current,{zoomControl:true,scrollWheelZoom:false}).setView(valid.length?[Number(valid[0].latitude),Number(valid[0].longitude)]:[53.4808,-2.2426],13);L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',{maxZoom:19,attribution:'© OpenStreetMap'}).addTo(map);const markerLayer=L.layerGroup();valid.forEach((s,i)=>L.circleMarker([Number(s.latitude),Number(s.longitude)],{radius:8,color:'#fff',weight:3,fillColor:'#6f5bd7',fillOpacity:1}).addTo(markerLayer).bindPopup((i+1)+'. '+s.name));markerLayer.addTo(map);stopMarkersRef.current=markerLayer;mapRef.current=map;return()=>{map.remove();mapRef.current=null}},[]);
 useEffect(()=>{const map=mapRef.current;if(!map)return;if(position&&Number.isFinite(position.latitude)&&Number.isFinite(position.longitude)){const ll=[position.latitude,position.longitude];if(!driverRef.current)driverRef.current=L.circleMarker(ll,{radius:9,color:'#fff',weight:3,fillColor:'#15966b',fillOpacity:1}).addTo(map).bindPopup('Your vehicle');else driverRef.current.setLatLng(ll)}},[position]);
 useEffect(()=>{if(!navigationTarget)return;setSteps([]);setStepIndex(0);setNavError('');setRouteState('Getting route…');lastRouteOrigin.current=null;if(stopMarkersRef.current)stopMarkersRef.current.clearLayers();if(routeRef.current){routeRef.current.remove();routeRef.current=null}},[navigationTarget?.id]);
 useEffect(()=>{if(!navigationTarget||!position||!mapRef.current)return;const targetLat=Number(navigationTarget.latitude),targetLon=Number(navigationTarget.longitude);if(!Number.isFinite(targetLat)||!Number.isFinite(targetLon)){setNavError('This stop needs a saved map location before navigation can start.');return}
 const previous=lastRouteOrigin.current;if(previous&&Math.hypot(position.latitude-previous.lat,position.longitude-previous.lon)<0.003&&previous.target===navigationTarget.id)return;
 lastRouteOrigin.current={lat:position.latitude,lon:position.longitude,target:navigationTarget.id};
 let cancelled=false;
 async function load(){try{setRouteState('Calculating route…');const url='https://router.project-osrm.org/route/v1/driving/'+position.longitude+','+position.latitude+';'+targetLon+','+targetLat+'?overview=full&geometries=geojson&steps=true';const response=await fetch(url);if(!response.ok)throw new Error('Routing service unavailable');const data=await response.json();if(data.code!=='Ok'||!data.routes?.length)throw new Error('No driving route found to this stop');if(cancelled)return;const route=data.routes[0];if(routeRef.current)routeRef.current.remove();routeRef.current=L.geoJSON(route.geometry,{style:{color:'#7665df',weight:6,opacity:.9}}).addTo(mapRef.current);mapRef.current.fitBounds(routeRef.current.getBounds(),{padding:[28,28]});const list=(route.legs||[]).flatMap(leg=>leg.steps||[]).filter(s=>s.distance>1).map(s=>({...s,instruction:instruction(s)}));setSteps(list);setStepIndex(0);setDistance(route.distance);setDuration(route.duration);setRouteState('Live route to '+navigationTarget.name)}catch(err){if(!cancelled){setNavError(err.message||'Could not calculate route');setRouteState('Route unavailable')}}}
 load();return()=>{cancelled=true}
 },[navigationTarget,position?.latitude,position?.longitude]);
 const current=steps[Math.min(stepIndex,Math.max(steps.length-1,0))];
 const vehicleReady=!!vehicle;
 return <section className="driver-map-card">
 {navigationTarget&&<div className="rydli-nav-panel"><div className="rydli-nav-top"><button type="button" className="rydli-nav-close" onClick={onCloseNavigation}>‹ Back</button><div><small>NAVIGATING TO</small><b>{navigationTarget.name}</b></div><span className="rydli-nav-live">IN APP</span></div><div className="rydli-nav-next"><small>NEXT INSTRUCTION</small><strong>{current?.instruction|| (navError?'Route unavailable':'Finding your route…')}</strong><div className="rydli-nav-metrics"><span>{distance==null?'--':(distance/1000).toFixed(1)+' km'} remaining</span><span>{duration==null?'--':Math.max(1,Math.ceil(duration/60))+' min'}</span></div></div>{navError&&<p className="rydli-nav-error">{navError}</p>}</div>}
 <div className="driver-map-head"><div><b>{navigationTarget?'Live navigation':'Route overview'}</b><small>{navigationTarget?routeState:(vehicleReady?'Standard road routing available for testing.':'Vehicle profile unavailable.')}</small></div><span>IN PORTAL</span></div>
 <div ref={node} className={navigationTarget?'driver-route-map rydli-nav-map':'driver-route-map'}/>
 {navigationTarget&&steps.length>0&&<div className="rydli-nav-steps">{steps.slice(stepIndex,stepIndex+4).map((s,i)=><div key={i} className={i===0?'current':''}><b>{s.instruction}</b><small>{s.distance<1000?Math.round(s.distance)+' m':(s.distance/1000).toFixed(1)+' km'}</small></div>)}</div>}
 <div className="driver-map-foot">{navigationTarget?'Standard car routing is being used for initial testing. It does not account for coach height, weight, width or restricted roads.':'Purple markers show route stops. Green marker shows your latest GPS position.'}</div>
 </section>
}
