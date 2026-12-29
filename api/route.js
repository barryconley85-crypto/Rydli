import hereRoute from './here-route.js';

function validPoint(point) {
  return point && Number.isFinite(Number(point.latitude)) &&
    Number.isFinite(Number(point.longitude)) &&
    Math.abs(Number(point.latitude)) <= 90 &&
    Math.abs(Number(point.longitude)) <= 180;
}

function requiredVehicleProfile(vehicle) {
  const required = ['height_m', 'width_m', 'length_m', 'current_weight_t'];
  return required.filter(key =>
    vehicle[key] === null || vehicle[key] === undefined || vehicle[key] === '' ||
    !Number.isFinite(Number(vehicle[key])) || Number(vehicle[key]) <= 0
  );
}

function tomtomError(data) {
  return data?.detailedError?.message || data?.error?.description ||
    data?.error?.message || data?.message || 'TomTom could not calculate this route.';
}

async function tomtomRoute(req, res) {
  if (req.method !== 'POST') return res.status(405).json({ error: 'Method not allowed' });

  const apiKey = process.env.TOMTOM_API_KEY;
  if (!apiKey) return res.status(503).json({ error: 'TomTom routing is not configured. Add TOMTOM_API_KEY to the Vercel project.' });

  const body = req.body || {};
  if (!validPoint(body.origin) || !validPoint(body.destination)) {
    return res.status(400).json({ error: 'A valid origin and destination are required.' });
  }

  const vehicle = body.vehicle || {};
  const missingProfile = requiredVehicleProfile(vehicle);
  if (missingProfile.length) {
    return res.status(422).json({
      error: 'Vehicle profile incomplete. Add and verify the vehicle height, width, length and current loaded weight before navigation.',
      missingProfile
    });
  }

  try {
    const origin = Number(body.origin.latitude) + ',' + Number(body.origin.longitude);
    const destination = Number(body.destination.latitude) + ',' + Number(body.destination.longitude);
    const params = new URLSearchParams({
      key: apiKey,
      travelMode: 'truck',
      vehicleCommercial: 'true',
      routeType: 'fastest',
      traffic: 'true',
      instructionsType: 'text',
      coordinatePrecision: 'full',
      report: 'effectiveSettings',
      language: 'en-GB',
      computeTravelTimeFor: 'all',
      sectionType: 'traffic'
    });
    // TomTom can return lane guidance and multiple announcement points when available.
    params.append('sectionType', 'lanes');
    params.set('instructionAnnouncementPoints', 'all');

    // TomTom Routing API v1 expects vehicle dimensions in metres and vehicle weights in kilograms.
    params.set('vehicleHeight', String(Number(vehicle.height_m)));
    params.set('vehicleWidth', String(Number(vehicle.width_m)));
    params.set('vehicleLength', String(Number(vehicle.length_m)));
    params.set('vehicleWeight', String(Math.round(Number(vehicle.current_weight_t) * 1000)));
    if (Number.isFinite(Number(vehicle.weight_per_axle_t)) && Number(vehicle.weight_per_axle_t) > 0) params.set('vehicleAxleWeight', String(Math.round(Number(vehicle.weight_per_axle_t) * 1000)));
    if (Number.isFinite(Number(vehicle.axle_count)) && Number(vehicle.axle_count) > 0) params.set('vehicleNumberOfAxles', String(Math.round(Number(vehicle.axle_count))));

    const url = 'https://api.tomtom.com/routing/1/calculateRoute/' +
      encodeURIComponent(origin + ':' + destination) + '/json?' + params.toString();
    const upstream = await fetch(url, { headers: { accept: 'application/json' } });
    const data = await upstream.json().catch(() => ({}));

    if (!upstream.ok) {
      return res.status(upstream.status).json({
        error: tomtomError(data),
        provider: 'tomtom',
        providerStatus: upstream.status
      });
    }

    const route = data.routes?.[0];
    const leg = route?.legs?.[0];
    const points = leg?.points || [];
    if (points.length < 2) {
      return res.status(422).json({ error: 'TomTom returned no usable route geometry.', provider: 'tomtom' });
    }

    const coordinates = points.map(point => [Number(point.longitude), Number(point.latitude)]);
    // TomTom v1 guidance is returned at route level, not inside each leg.
    const instructions = route?.guidance?.instructions || [];
    const cumulative = [0];
    for (let i = 1; i < points.length; i++) {
      const a = points[i - 1];
      const b = points[i];
      const rad = value => value * Math.PI / 180;
      const lat1 = rad(Number(a.latitude));
      const lat2 = rad(Number(b.latitude));
      const dLat = lat2 - lat1;
      const dLon = rad(Number(b.longitude) - Number(a.longitude));
      const h = Math.sin(dLat / 2) ** 2 + Math.cos(lat1) * Math.cos(lat2) * Math.sin(dLon / 2) ** 2;
      cumulative.push(cumulative[i - 1] + 6371000 * 2 * Math.atan2(Math.sqrt(h), Math.sqrt(1 - h)));
    }
    const actionPoints = instructions.map(instruction => {
      const pointIndex = Number.isInteger(Number(instruction.pointIndex))
        ? Math.max(0, Math.min(points.length - 1, Number(instruction.pointIndex)))
        : 0;
      return {
        offset: pointIndex,
        pointIndex,
        instruction: instruction.message || instruction.combinedMessage || instruction.maneuver || 'Continue',
        routeDistance: cumulative[pointIndex],
        announcementPoints: ['earlyWarningAnnouncement', 'mainAnnouncement', 'confirmationAnnouncement']
          .map(key => instruction[key])
          .filter(point => point?.point && Number.isInteger(point.pointIndex))
          .map(point => ({ pointIndex: point.pointIndex, maneuver: point.maneuver, distanceInMeters: point.distanceInMeters, location: { latitude: point.point.latitude, longitude: point.point.longitude } }))
      };
    });
    const actionOffsets = actionPoints.map((action, index) => ({
      offset: action.offset,
      length: Math.max(0, (actionPoints[index + 1]?.routeDistance ?? cumulative[cumulative.length - 1]) - action.routeDistance),
      instruction: action.instruction
    }));

    const summary = route.summary || {};
    const laneGuidance = (route?.sections || [])
      .filter(section => section.sectionType === 'LANES' && Array.isArray(section.lanes))
      .map(section => ({
        startPointIndex: section.startPointIndex,
        endPointIndex: section.endPointIndex,
        lanes: section.lanes.map(lane => ({ directions: lane.directions || [], follow: lane.follow || null }))
      }));
    return res.status(200).json({
      provider: 'tomtom',
      transportMode: 'truck',
      vehicleProfileApplied: {
        height_m: Number(vehicle.height_m),
        width_m: Number(vehicle.width_m),
        length_m: Number(vehicle.length_m),
        current_weight_kg: Math.round(Number(vehicle.current_weight_t) * 1000),
        axle_count: Number(vehicle.axle_count) || null,
        weight_per_axle_kg: Number.isFinite(Number(vehicle.weight_per_axle_t)) ? Math.round(Number(vehicle.weight_per_axle_t) * 1000) : null
      },
      effectiveSettings: data.effectiveSettings || null,
      laneGuidance,
      routes: [{
        sections: [{
          coordinates,
          actions: actionOffsets,
          summary: {
            length: Number(summary.lengthInMeters) || 0,
            duration: Number(summary.travelTimeInSeconds) || 0
          }
        }]
      }]
    });
  } catch (error) {
    return res.status(500).json({ error: error?.message || 'Unexpected TomTom routing error.', provider: 'tomtom' });
  }
}

export default async function handler(req, res) {
  const provider = (process.env.ROUTING_PROVIDER || 'here').toLowerCase();
  if (provider === 'tomtom') return tomtomRoute(req, res);
  return hereRoute(req, res);
}
