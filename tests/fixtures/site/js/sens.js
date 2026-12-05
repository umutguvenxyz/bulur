/* Bolum 5: JS icinde gecen hassas dosya referanslari (sentetik) */
var files = ["backup.zip", ".env", "dump.tar.gz", "settings.ini", "/backup/db_2024.sql",
             "config/prod.yml", "/keys/server.pem", "/old/index.php.bak"];
var noise = ["/static/logo.png", "/css/app.css", ".zip", ".pdf", "console.log", "menu.save", "event.key"];
var pkg = require("./package.json");
var accept = ".zip,.rar,.7z";
var docs = "/uploads/rapor-2024.pdf", meta = "/composer.lock", log = "/logs/error.log";
var bucket = "https://demo-bucket.s3.eu-west-1.amazonaws.com/yedek/dump.sql";
var disari = "https://baska-site.invalid/gizli/backup.zip";
var esc = {\"cfg\":\"/conf/app.toml\"};
var api = "/api/v1/export";
