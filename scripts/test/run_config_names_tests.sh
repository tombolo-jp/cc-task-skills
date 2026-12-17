#!/usr/bin/env bash
# list_config_names.py が秘密の値を出さず、キー名とホスト名を出すことを確かめる
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -r "$TMP"' EXIT

cat > "$TMP/wp-config.php" <<'E'
<?php
define( 'DB_PASSWORD', 'LEAK-db' );
define('AUTH_KEY',         'LEAK(a),b;"x');
define( "SMTP_PASS", "LEAK.smtp.example" );
define( 'SMTP_HOST', 'smtp.gmail.com' );
define( 'WP_DEBUG', true );
if ( ! defined( 'X' ) ) { define( 'STRIPE_SECRET', 'LEAK-stripe' ); }
$api_token = 'LEAK-token';
$conf = array( 'password' => 'LEAK-inline' );
	'webhook' => 'https://hooks.slack.com/services/LEAK/LEAK',
require __DIR__ . '/wp-config-ddev.php';
LEAK-continued line
send_to( "https://LEAK.example.com/LEAK" );
define( 'API_HOST', getenv( 'LEAK_HOST' ) );
E
cat > "$TMP/dotenv.txt" <<'E'
# API_KEY=LEAK-comment
export API_KEY=LEAK-key
DATABASE_URL=mysql://user:LEAK@db.example.com:3306/app
BROKEN_URL=mysql://user:LEAK/more@db.example.com/app
MAIL_HOST=smtp.sendgrid.net:587
MAIL_MAILER=smtp
DB_HOST=LEAK-not-a-host
EMPTY=
PRIVATE_KEY="-----BEGIN PRIVATE KEY-----
LEAKabc=
LEAKdef==
-----END PRIVATE KEY-----"
AFTER_PEM=LEAK-after
MULTILINE="LEAK-first
LEAKmixed1=
LEAKmixed2==
LEAKmixed3=abc"
AFTER_MULTILINE=LEAK
lowercase_key: LEAK-yaml
E
cat > "$TMP/compose.yaml" <<'E'
services:
  web:
    environment:
      - SENTRY_DSN=https://LEAK@o1.ingest.sentry.io/1
      - "TOKEN=LEAK"
      MP_SMTP_RELAY_HOST: relay.example.com
      "json_secret": "LEAK",
E

OUT="$(python3 "$ROOT/skills/task-verify/scripts/list_config_names.py" "$TMP/wp-config.php" "$TMP/dotenv.txt" "$TMP/compose.yaml")"
fail=0
if printf '%s\n' "$OUT" | grep LEAK; then
  echo "FAIL: 値が出力された（上の行）"
  fail=1
fi
while IFS= read -r want; do
  printf '%s\n' "$OUT" | grep -qF -- "$want" || { echo "FAIL: 出力に無い: $want"; fail=1; }
done <<'E'
DB_PASSWORD [値あり]
 AUTH_KEY [値あり]
SMTP_PASS [値あり]
SMTP_HOST [ホスト: smtp.gmail.com]
WP_DEBUG [値: true]
STRIPE_SECRET [値あり]
webhook [ホスト: hooks.slack.com]
読み込み wp-config-ddev.php
 API_KEY [値あり]
DATABASE_URL [ホスト: db.example.com]
BROKEN_URL [ホスト: 判別できない]
MAIL_HOST [ホスト: smtp.sendgrid.net]
MAIL_MAILER [値: smtp]
DB_HOST [ホスト: ドメイン名ではない]
API_HOST [ホスト: 判別できない]
wp-config.php:13: 解釈できない行（通信先を含みうる）
EMPTY [空]
AFTER_PEM [値あり]
AFTER_MULTILINE [値あり]
SENTRY_DSN [ホスト: o1.ingest.sentry.io]
 TOKEN [値あり]
MP_SMTP_RELAY_HOST [ホスト: relay.example.com]
json_secret [値あり]
解釈できない行
E
if [ "$fail" = 0 ]; then
  echo "PASS: 値の出力なし。期待したキーとホストをすべて表示"
else
  printf '%s\n' "$OUT"
fi
exit "$fail"
