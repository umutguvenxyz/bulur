/* Bolum 2: WebSocket adresleri (sentetik) */
var live = new WebSocket("wss://127.0.0.1/socket");
var feed = new WebSocket('ws://127.0.0.1:8080/live');
var dyn = new WebSocket(`wss://${location.host}/ws`);
var ext = new WebSocket("wss://baska-site.invalid/x");
var api = "/api/ws/token";
