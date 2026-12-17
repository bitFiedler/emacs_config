// Livedown-compatible live updates with visible, persistent reconnection.
(function () {
  'use strict';
  var status = document.createElement('div');
  status.id = 'emacs-markdown-connection';
  status.setAttribute('role', 'status');
  status.hidden = true;
  document.body.appendChild(status);
  var clearStatus;
  function message(text, transient) {
    clearTimeout(clearStatus);
    status.textContent = text;
    status.hidden = !text;
    if (transient) clearStatus = setTimeout(function () { status.hidden = true; }, 1800);
  }
  var connected = false;
  var socket = window.io(window.location.origin, {
    reconnection: true, reconnectionAttempts: Infinity,
    reconnectionDelay: 500, reconnectionDelayMax: 2000, timeout: 5000
  });
  socket.on('connect', function () {
    if (connected) message('Preview reconnected', true);
    connected = true;
  });
  socket.on('disconnect', function (reason) {
    message('Preview disconnected — reconnecting…');
    if (reason === 'io server disconnect') socket.connect();
  });
  socket.on('connect_error', function () { message('Preview disconnected — reconnecting…'); });
  socket.on('preview-ready', function (token) {
    if (window.emacsMarkdownServerToken && window.emacsMarkdownServerToken !== token) {
      // A server restart can change the runtime or scripts. A fresh document
      // also clears the renderer singleton retained by a simple content swap.
      var url = new URL(window.location.href);
      url.searchParams.set('preview', token);
      window.location.replace(url.href);
      return;
    }
    window.emacsMarkdownServerToken = token;
  });
  socket.on('content', function (html) {
    window.$('.markdown-body').html(html);
  });
  socket.on('title', function (title) { document.title = title; });
  socket.on('preview-error', function (error) { message(error); });
  socket.on('kill', function () {
    // Older Livedown servers used this event on shutdown. Keep the page alive
    // so the replacement local server can be reached instead of closing it.
    message('Preview stopped — reconnecting…');
    socket.disconnect(); socket.connect();
  });
}());
