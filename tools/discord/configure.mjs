// One-time setup on the owner's computer. Nothing here runs on Vercel.
// Never pass a bot token on the command line or put one in a web build.
import { createInterface } from 'node:readline/promises';
import { Writable } from 'node:stream';
import { pathToFileURL } from 'node:url';
import { applicationId, command, verificationKey } from '../watch_party/invite/lib/discord.js';
import { origin } from '../watch_party/invite/links.js';

const endpoint = origin + '/api/discord';
const commands = '/applications/' + applicationId + '/commands';
const personal = { oauth2_install_params: { scopes: ['applications.commands'], permissions: '0' } };

export async function setup(token, { fetcher = fetch, check = false } = {}) {
  if (!token || /\s/.test(token)) throw Error('Se necesita el token del bot de la aplicación de Eri.');
  async function call(path, method = 'GET', payload) {
    let response;
    try {
      response = await fetcher('https://discord.com/api/v10' + path, {
        method, redirect: 'error', signal: AbortSignal.timeout(12000),
        headers: { Authorization: 'Bot ' + token, 'Content-Type': 'application/json' },
        ...(payload ? { body: JSON.stringify(payload) } : {}),
      });
    } catch { throw Error('No se pudo contactar con Discord. Revisa la conexión.'); }
    if (!response.ok) {
      if ([401,403].includes(response.status)) throw Error('Discord rechazó el acceso del bot de Eri.');
      if (response.status === 429) throw Error('Discord pidió esperar antes de continuar.');
      throw Error('Discord devolvió HTTP ' + response.status + ' al procesar ' + method + ' ' + path);
    }
    return response.json();
  }
  const app = await call('/applications/@me');
  if (app.id !== applicationId || app.verify_key?.toLowerCase() !== verificationKey) {
    throw Error('La aplicación o su clave pública no corresponde a Eri. No se han hecho cambios.');
  }
  if (app.interactions_endpoint_url !== endpoint) {
    throw Error('Guarda ' + endpoint + ' en Interactions Endpoint URL desde General Information.');
  }
  const current = (await call(commands)).find(row => row.type === 1 && row.name === command.name);
  if (current && (current.description !== command.description ||
      current.integration_types?.some(type => type !== 1) ||
      current.options?.some(option => !command.options.some(item => item.name === option.name)))) {
    throw Error('Existe otro comando /eri. Se conserva sin cambios. Revisa sus opciones en Discord.');
  }
  const config = app.integration_types_config ?? {};
  const canInstall = config[1]?.oauth2_install_params?.scopes?.includes('applications.commands');
  const ready = item => item?.application_id === applicationId && item.name === command.name &&
    item.integration_types?.includes(1) && command.contexts.every(id => item.contexts?.includes(id)) &&
    command.options.every(({name}) => item.options?.some(option => option.name === name));
  if (check) {
    if (!canInstall || !ready(current)) throw Error('La instalación personal o /eri aún no se han configurado.');
    return;
  }
  if (config[1] && !canInstall && config[1].oauth2_install_params?.scopes?.length)
    throw Error('Conservé los permisos actuales. Añade applications.commands a User Install en Discord.');
  if (!canInstall) {
    // Leave guild installation, roles, OAuth redirects, and the app icon untouched.
    const updated = await call('/applications/@me', 'PATCH', {
      integration_types_config: { ...config, 1: personal },
    });
    if (!updated.integration_types_config?.[1]?.oauth2_install_params?.scopes?.includes('applications.commands'))
      throw Error('Activa User Install con applications.commands en Installation y vuelve a intentarlo.');
  }
  // Never bulk-overwrite the application's command list.
  const registered = await call(commands, 'POST', command);
  if (!ready(registered) || !ready(await call(commands + '/' + registered.id))) {
    throw Error('No se pudo comprobar /eri tras el registro.');
  }
}

async function localToken() {
  if (process.env.ERI_DISCORD_BOT_TOKEN) return process.env.ERI_DISCORD_BOT_TOKEN.trim();
  if (!process.stdin.isTTY) throw Error('Abre una terminal local para introducir el token de forma privada.');
  const hidden = new Writable({ write(_data, _encoding, done) { done(); } });
  const reader = createInterface({ input: process.stdin, output: hidden, terminal: true, historySize: 0 });
  reader.on('SIGINT', () => process.exit(130));
  process.stdout.write('Token del bot de Eri (oculto, solo se usa con discord.com y no se guarda) ');
  try { return (await reader.question('')).trim(); }
  finally { reader.close(); process.stdout.write('\n'); }
}
if (process.argv[1] && pathToFileURL(process.argv[1]).href === import.meta.url) {
  try {
    await setup(await localToken(), {check: process.argv.includes('--check')});
    console.log('Verificación correcta. Eri admite la instalación personal y el comando /eri en Discord.');
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
