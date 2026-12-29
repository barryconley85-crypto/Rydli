export default async function handler(req, res) {
  if (req.method !== 'GET') return res.status(405).json({ error: 'Method not allowed' });
  const apiKey = process.env.TOMTOM_API_KEY;
  if (!apiKey) return res.status(503).json({ error: 'TomTom map tiles are not configured.' });
  const z = Number(req.query?.z), x = Number(req.query?.x), y = Number(req.query?.y);
  if (![z,x,y].every(Number.isInteger) || z < 0 || z > 22 || x < 0 || y < 0 || x >= 2 ** z || y >= 2 ** z) return res.status(400).json({ error: 'Invalid map tile coordinates.' });
  try {
    const url = 'https://api.tomtom.com/maps/orbis/display/raster/tile/' + z + '/' + x + '/' + y + '?apiVersion=2&style=street-light&tileSize=256&geopoliticalView=Unified&key=' + encodeURIComponent(apiKey);
    const upstream = await fetch(url, { headers: { accept: 'image/png' } });
    if (!upstream.ok) return res.status(upstream.status).json({ error: 'TomTom base map tile unavailable.' });
    const image = Buffer.from(await upstream.arrayBuffer());
    res.setHeader('Content-Type', 'image/png');
    res.setHeader('Cache-Control', 'public, s-maxage=86400, stale-while-revalidate=604800');
    return res.status(200).send(image);
  } catch (error) {
    return res.status(502).json({ error: error?.message || 'TomTom base map request failed.' });
  }
}
