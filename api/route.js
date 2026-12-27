import hereRoute from './here-route.js';

function validPoint(point) {
  return point && Number.isFinite(Number(point.latitude)) &&
    Number.isFinite(Number(point.longitude)) &&
    Math.abs(Number(point.latitude)) <= 90 &&
    Math.abs(Number(point.longitude)) <= 180;
}

function requiredVehicleProfile(vehicle) {
  const required = ['height_m', 'width_m', 'length_m', 'gross_weight_t', 'current_weight_t', 'axle_count', 'weight_per_axle_t'];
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
      error: 'Vehicle profile incomplete. Add and verify height, width, length, gross weight, current loaded weight, axle count and loaded weight per axle before navigation.',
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
      language: 'en-GB',
      computeTravelTimeFor: 'all',
      sectionType: 'traffic'
    });

    // TomTom Maps Routing API v1 truck dimensions use centimetres and kilograms.
    params.set('vehicleHeight', String(Math.round(Number(vehicle.height_m) * 100)));
    params.set('vehicleWidth', String(Math.round(Number(vehicle.width_m) * 100)));
    params.set('vehicleLength', String(Math.round(Number(vehicle.length_m) * 100)));
    params.set('vehicleWeight', String(Math.round(Number(vehicle.current_weight_t) * 1000)));
    params.set('vehicleAxleWeight', String(Math.round(Number(vehicle.weight_per_axle_t) * 1000)));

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
    const instructions = leg?.guidance?.instructions || [];
    const actionOffsets = instructions.map(instruction => {
      const offsetMetres = Number(instruction.routeOffsetInMeters) || 0;
      let walked = 0;
      let offset = 0;
      for (let i = 1; i < points.length; i++) {
        const a = points[i - 1];
        const b = points[i];
        const rad = value => value * Math.PI / 180;
        const lat1 = rad(Number(a.latitude));
        const lat2 = rad(Number(b.latitude));
        const dLat = lat2 - lat1;
        const dLon = rad(Number(b.longitude) - Number(a.longitude));
        const h = Math.sin(dLat / 2) ** 2 + Math.cos(lat1) * Math.cos(lat2) * Math.sin(dLon / 2) ** 2;
        walked += 6371000 * 2 * Math.atan2(Math.sqrt(h), Math.sqrt(1 - h));
        if (walked >= offsetMetres) { offset = i; break; }
        offset = i;
      }
      return {
        offset,
        length: Number(instruction.travelTimeInSeconds) || 0,
        instruction: instruction.message || instruction.maneuver || 'Continue'
      };
    });

    const summary = route.summary || {};
    return res.status(200).json({
      provider: 'tomtom',
      transportMode: 'truck',
      vehicleProfileApplied: {
        height_cm: Math.round(Number(vehicle.height_m) * 100),
        width_cm: Math.round(Number(vehicle.width_m) * 100),
        length_cm: Math.round(Number(vehicle.length_m) * 100),
        gross_weight_kg: Math.round(Number(vehicle.gross_weight_t) * 1000),
        current_weight_kg: Math.round(Number(vehicle.current_weight_t) * 1000),
        axle_count: Number(vehicle.axle_count),
        weight_per_axle_kg: Math.round(Number(vehicle.weight_per_axle_t) * 1000)
      },
      routes: [{
        sections: [{
          coordinates,
          actions,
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
