// Local preview server using the installed Livedown parser, UI and libraries.
const fs = require('node:fs');
const path = require('node:path');
const http = require('node:http');
const {randomUUID} = require('node:crypto');
const {createRequire} = require('node:module');
const args = process.argv.slice(2);
const option = name => args[args.indexOf(name) + 1];
const source = path.resolve(args[1]);
const livedown = fs.realpathSync(option('--livedown'));
const root = path.dirname(path.dirname(livedown));
const fromLivedown = createRequire(path.join(root, 'package.json'));
const express = fromLivedown('express');
const app = express();
const server = http.createServer(app);
const io = fromLivedown('socket.io')(server);
const md = require('./my-markdown-render.cjs').createRenderer(livedown);
const port = Number(option('--port'));
const token = randomUUID();
app.get('/', (_, res) => res.sendFile(path.join(root, 'index.html')));
app.get('/client.js', (_, res) => res.sendFile(path.join(__dirname, 'assets/markdown-preview-client.js')));
app.use('/__emacs_markdown_assets', express.static(path.resolve(option('--assets')), {
  dotfiles: 'deny', maxAge: '1y', immutable: true,
}));
app.use(express.static(path.join(root, 'public')));
app.use(express.static(path.dirname(source)));
const content = () => md.render(fs.readFileSync(source, 'utf8'));
io.on('connection', socket => {
  socket.emit('preview-ready', token);
  socket.emit('title', path.basename(source));
  socket.emit('content', content());
});
const watcher = fromLivedown('chokidar').watch(source);
watcher.on('change', () => {
  try { io.emit('content', content()); }
  catch (error) { console.error('Preview update:', error.message); }
});
app.delete('/', (_, res) => { res.end(); server.close(() => process.exit()); io.close(); });
server.on('error', error => { console.error(error.message); process.exit(1); });
server.listen(port, '127.0.0.1', () => {
  const url = 'http://localhost:' + server.address().port;
  console.log('[livedown] markdowning started on ' + url);
  if (args.includes('--open')) fromLivedown('opn')(url).catch(error => console.error(error.message));
});
