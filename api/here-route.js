export default async function handler(req, res) {
  if (req.method !== 'POST') return res.status(405).json({ error: 'Method not allowed' });
  const apiKey = process.env.HERE_API_KEY;
  if (!apiKey) return res.status(503).json({ error: 'HERE routing is not configured. Add HERE_API_KEY to the Rydli Vercel project environment.' });
  try {
    const body = req.body || {};
    const validPoint = p => p && Number.isFinite(Number(p.latitude)) && Number.isFinite(Number(p.longitude)) && Math.abs(Number(p.latitude)) <= 90 && Math.abs(Number(p.longitude)) <= 180;
    if (!validPoint(body.origin) || !validPoint(body.destination)) return res.status(400).json({ error: 'A valid origin and destination are required.' });
    const vehicle = body.vehicle || {};
    const requiredProfile = ['height_m','width_m','length_m','gross_weight_t','current_weight_t','axle_count','weight_per_axle_t'];
    const missingProfile = requiredProfile.filter(key => vehicle[key] === null || vehicle[key] === undefined || vehicle[key] === '' || !Number.isFinite(Number(vehicle[key])) || Number(vehicle[key]) <= 0);
    if (missingProfile.length) return res.status(422).json({ error: 'Vehicle profile incomplete. Add and verify height, width, length, gross weight, current loaded weight, axle count and loaded weight per axle before navigation.', missingProfile });
    const mode = 'truck';
    const params = new URLSearchParams({
      origin: Number(body.origin.latitude) + ',' + Number(body.origin.longitude),
      destination: Number(body.destination.latitude) + ',' + Number(body.destination.longitude),
      transportMode: mode,
      routingMode: 'fast',
      return: 'polyline,summary,actions,instructions',
      spans: 'notices',
      apiKey
    });
    const add = (key, value, factor = 1) => { const n = Number(value); if (value !== null && value !== undefined && value !== '' && Number.isFinite(n) && n > 0) params.set(key, String(Math.round(n * factor))); };
    add('vehicle[height]', vehicle.height_m, 100);
    add('vehicle[width]', vehicle.width_m, 100);
    add('vehicle[length]', vehicle.length_m, 100);
    add('vehicle[grossWeight]', vehicle.gross_weight_t, 1000);
    add('vehicle[currentWeight]', vehicle.current_weight_t, 1000);
    add('vehicle[weightPerAxle]', vehicle.weight_per_axle_t, 1000);
    add('vehicle[axleCount]', vehicle.axle_count);
    const upstream = await fetch('https://router.hereapi.com/v8/routes?' + params.toString(), { headers: { accept: 'application/json' } });
    const data = await upstream.json();
    if (!upstream.ok) return res.status(upstream.status).json({ error: data?.cause || data?.title || data?.message || 'HERE could not calculate this route.', details: data });
    const route = data.routes?.[0];
    if (!route?.sections?.length) return res.status(422).json({ error: 'HERE did not return a valid route.' });
    const sectionNotices = route.sections.flatMap(s => s.notices || []);
    const critical = [...new Map(sectionNotices.filter(n => n.severity === 'critical').map(n => [JSON.stringify(n), n])).values()];
    return res.status(200).json({ routes: data.routes, transportMode: mode, vehicleProfileApplied: { height_cm: Math.round(Number(vehicle.height_m) * 100), width_cm: Math.round(Number(vehicle.width_m) * 100), length_cm: Math.round(Number(vehicle.length_m) * 100), gross_weight_kg: Math.round(Number(vehicle.gross_weight_t) * 1000), current_weight_kg: Math.round(Number(vehicle.current_weight_t) * 1000), axle_count: Number(vehicle.axle_count), weight_per_axle_kg: Math.round(Number(vehicle.weight_per_axle_t) * 1000) }, criticalNotices: critical });
  } catch (error) {
    return res.status(500).json({ error: error?.message || 'Unexpected HERE routing error.' });
  }
}