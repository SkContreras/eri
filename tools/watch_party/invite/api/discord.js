import { interactions } from '../lib/interactions.js';

const handle = interactions();

export async function POST(request) {
  return handle(request);
}
