/* bulur test fixture: ana uygulama (sentetik, gercek hedef verisi DEGIL) */
var routes = {
  news: "/tr/api/haberler",
  apply: "/tr/hizmetler/basvuru",
  enNews: "/en/api/news",
  spec: "https://www.w3.org/TR/html5/",
  abs: "http://127.0.0.1:9999/api/abs/list",
  other: "https://baska-site.invalid/api/disarida",
  bucket: "https://demo-bucket.s3.eu-west-1.amazonaws.com/uploads/rapor",
  user: `/api/users/${id}/profile`,
  php: "get_data.php?id=1"
};
var noise = ["/static/logo.png", "Europe/Istanbul", "./locale/tr", "hh/mm/ss", "/css/app.css"];
var cfg = { clientSecret: "Qw7Er9Ty2Ui4Op6As8Df", password: "Deneme54" };
var aws = "AKIAIOSFODNN7EXAMPLE";
var ui = { key: "Enter", apiKey: "YOUR_API_KEY", token: "${t}", requestId: "550e8400-e29b-41d4-a716-446655440000" };
fetch("/api/v2/orders?status=open").then(function (r) { return r.json(); });
