// Provider-neutral routing endpoint used by the driver app.
// Keep provider-specific request/response handling behind this boundary so
// HERE can be replaced with a commercially suitable routing provider later
// without changing the driver navigation UI.
import hereRoute from './here-route.js';

export default async function handler(req, res) {
  return hereRoute(req, res);
}
