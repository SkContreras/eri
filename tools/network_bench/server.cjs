// Fixed loopback fixtures. The SOCKS endpoint can only reach this TLS server.
const fs = require('node:fs');
const net = require('node:net');
const http2 = require('node:http2');
const host = '127.0.0.1';
const sessions = new Map();
const tunnels = new Set();
const api = http2.createSecureServer({
  allowHTTP1: true, key: fs.readFileSync(process.argv[2]),
  cert: fs.readFileSync(process.argv[3]), keepAliveTimeout: 150000,
});
api.on('request', (req, res) => {
  const port = req.socket.remotePort;
  if (!sessions.has(port)) sessions.set(port, sessions.size + 1);
  res.setHeader('x-connection', sessions.get(port));
  res.setHeader('x-socks', tunnels.has(port) ? 'yes' : 'no');
  res.setHeader('x-version', req.httpVersionMajor);
  if (req.method === 'HEAD') return res.end();
  setTimeout(() => res.end(JSON.stringify([{title: 'A', url: '/series/1'}])), 2);
});
const stalled = net.createServer(s => { s.on('error', () => {}); s.resume(); });
const socks = net.createServer(socket => {
  socket.on('error', () => {});
  // Only a no-auth SOCKS5 greeting and CONNECT to localhost are expected.
  const read = (n, callback) => {
    const chunk = socket.read(n);
    if (chunk === null) socket.once('readable', () => read(n, callback));
    else callback(chunk);
  };
  read(4, greeting => {
    if (greeting.toString('hex') !== '05020002') return socket.destroy();
    socket.write(Buffer.from([5, 0]));
    read(16, req => {
      if (req.subarray(0,5).toString('hex') !== '0501000309' ||
          req.subarray(5,14).toString() !== 'localhost' ||
          req.readUInt16BE(14) !== api.address().port) return socket.destroy();
      const link = net.connect(api.address().port, host, () => {
        tunnels.add(link.localPort);
        socket.write(Buffer.from([5,0,0,1,127,0,0,1,0,0]));
        socket.pipe(link).pipe(socket);
      });
      socket.on('close', () => link.destroy());
      link.on('error', () => socket.destroy());
    });
  });
});
const listen = server => new Promise(resolve => server.listen(0,host,()=>resolve(server.address().port)));
Promise.all([api,socks,stalled].map(listen)).then(ports => console.log(JSON.stringify(ports)));
