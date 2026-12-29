export default async function handler(req, res) {
  if (req.method !== 'GET') return res.status(405).json({ error: 'Method not allowed' });
  const apiKey = process.env.TOMTOM_API_KEY;
  if (!apiKey) return res.status(503).json({ error: 'Traffic tiles are not configured.' });
  const z = Number(req.query?.z);
  const x = Number(req.query?.x);
  const y = Number(req.query?.y);
  if (![z, x, y].every(Number.isInteger) || z < 0 || z > 22 || x < 0 || y < 0 || x >= 2 ** z || y >= 2 ** z) {
    return res.status(400).json({ error: 'Invalid traffic tile coordinates.' });
  }
  const layer = req.query?.layer === 'incidents' ? 'incidents' : 'flow';
  try {
    const upstreamPath = layer === 'incidents' ? `incidents/s0/${z}/${x}/${y}.png` : `flow/relative0/${z}/${x}/${y}.png`;
    const url = `https://api.tomtom.com/traffic/map/4/tile/${upstreamPath}?tileSize=256&key=${encodeURIComponent(apiKey)}`;
    const upstream = await fetch(url);
    if (!upstream.ok) return res.status(upstream.status).json({ error: 'TomTom traffic tile unavailable.' });
    const image = Buffer.from(await upstream.arrayBuffer());
    res.setHeader('Content-Type', 'image/png');
    res.setHeader('Cache-Control', 'public, s-maxage=60, stale-while-revalidate=120');
    return res.status(200).send(image);
  } catch (error) {
    return res.status(502).json({ error: error?.message || 'Traffic tile request failed.' });
  }
}