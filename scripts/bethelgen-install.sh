#!/bin/bash
#
# bethelgen-install.sh
# Purpose : Install the BethelGen Client Services Portal on a clean
#           Ubuntu Server 24.04 LTS: platform packages, application files,
#           database, configuration, web server, and a final check.
# Authors : Apin, Kimberly N. (BSIT 4A, Group 9, BethelGen)
# Usage   : sudo bethelgen-install.sh RELEASE_ARCHIVE
#           bethelgen-install.sh --help
# Needs   : /etc/bethelgen/db-pw.conf (owner root, mode 600) with the
#           lines DB_NAME=, DB_USER= and DB_PASS=, created by the admin first.
# AI use  : Written with the help of Claude (Anthropic), an AI assistant.
#           AI-assisted lines: the entire file (line 1 to the last line).
#           Every line was reviewed and is understood by the authors.
#

# ---- Settings ----
APP_DIR="/var/www/bethelgen"
CONF_FILE="/etc/bethelgen/db-pw.conf"
ENV_FILE="$APP_DIR/.env"
SITE_FILE="/etc/apache2/sites-available/bethelgen.conf"
PACKAGES="apache2 mariadb-server php8.3 libapache2-mod-php8.3 php8.3-mysql php8.3-xml php8.3-curl php8.3-mbstring"

# ---- Helper functions ----
usage() {
    cat <<EOF
Usage: sudo $(basename "$0") RELEASE_ARCHIVE
       $(basename "$0") --help

Installs the BethelGen portal on a clean Ubuntu Server 24.04 LTS.

Arguments:
  RELEASE_ARCHIVE   the release file, for example bethelgen-release.tar.gz

Options:
  --help            show this message and exit

Before running, create $CONF_FILE (owner root, mode 600) containing:
  DB_NAME=bethel_portal
  DB_USER=betheldb_user
  DB_PASS=your-password

Exit status:
  0 success, 1 wrong usage, 2 not root, 3 missing or wrong prerequisite,
  4 an installation step failed, 5 the final check failed

Example:
  sudo $(basename "$0") /home/kim/bethelgen-release.tar.gz
EOF
}

# fail CODE MESSAGE : print a clear failure message and stop with CODE
fail() {
    echo "FAILURE: $2" >&2
    exit "$1"
}

# step TEXT : print a heading for each stage
step() {
    echo
    echo "==> $1"
}

# set_env KEY VALUE : replace the line KEY=... in .env
set_env() {
    sed -i "s|^$1=.*|$1=$2|" "$ENV_FILE"
}

# ---- Check what the script needs, before doing any work ----
if [ "$1" = "--help" ]; then
    usage
    exit 0
fi
if [ $# -ne 1 ]; then
    usage >&2
    exit 1
fi
if [ "$(id -u)" -ne 0 ]; then
    fail 2 "run this script as root (use sudo)."
fi

command -v curl > /dev/null || fail 3 "the curl command is required."

ARCHIVE=$(readlink -f "$1")
[ -f "$ARCHIVE" ] || fail 3 "release archive not found: $1"
tar -tzf "$ARCHIVE" > /dev/null 2>&1 || fail 3 "the archive is damaged or not a .tar.gz file: $ARCHIVE"

if [ -e "$APP_DIR" ]; then
    fail 3 "$APP_DIR already exists. This script installs on a clean server only."
fi

[ -f "$CONF_FILE" ] || fail 3 "password file not found: $CONF_FILE (see --help)"
[ "$(stat -c %U "$CONF_FILE")" = "root" ] || fail 3 "$CONF_FILE must be owned by root."
[ "$(stat -c %a "$CONF_FILE")" = "600" ] || fail 3 "$CONF_FILE must have permissions 600."

DB_NAME=$(grep '^DB_NAME=' "$CONF_FILE" | cut -d= -f2-)
DB_USER=$(grep '^DB_USER=' "$CONF_FILE" | cut -d= -f2-)
DB_PASS=$(grep '^DB_PASS=' "$CONF_FILE" | cut -d= -f2-)
for VALUE in "$DB_NAME" "$DB_USER" "$DB_PASS"; do
    echo "$VALUE" | grep -qE '^[A-Za-z0-9_]+$' \
        || fail 3 "DB_NAME, DB_USER and DB_PASS in $CONF_FILE must be set, using only letters, numbers and _"
done

echo "All checks passed. Starting installation."

# ---- 1. Platform packages ----
step "1/9 Installing platform packages"
apt-get -o DPkg::Lock::Timeout=300 update || echo "WARNING: could not update package lists (no internet?). Using the local package cache."
apt-get -o DPkg::Lock::Timeout=300 install -y $PACKAGES || fail 4 "package installation failed."

# ---- 2. Application files ----
step "2/9 Extracting the application to $APP_DIR"
cd /var/www || fail 4 "cannot enter /var/www"
tar -xzf "$ARCHIVE" || fail 4 "extraction failed."
[ -d "$APP_DIR" ] || fail 4 "the archive did not contain a bethelgen/ folder."
tar -dzf "$ARCHIVE" || fail 4 "the extracted files do not match the archive."
echo "Extracted and verified with tar -dzf."

# ---- 3. Ownership and permissions ----
step "3/9 Setting ownership and permissions"
chown -R root:www-data "$APP_DIR"
find "$APP_DIR" -type d -exec chmod 750 {} +
find "$APP_DIR" -type f -exec chmod 640 {} +
chown -R www-data:www-data "$APP_DIR/storage" "$APP_DIR/bootstrap/cache"
echo "Code: root:www-data (read-only for Apache). storage and bootstrap/cache: www-data (writable)."

# ---- 4. Database and database user ----
step "4/9 Creating database $DB_NAME and user $DB_USER"
mariadb <<SQL || fail 4 "database setup failed."
CREATE DATABASE IF NOT EXISTS $DB_NAME CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS '$DB_USER'@'localhost' IDENTIFIED BY '$DB_PASS';
GRANT ALL PRIVILEGES ON $DB_NAME.* TO '$DB_USER'@'localhost';
SQL
echo "Database and user ready."

# ---- 5. Configuration file (.env) ----
step "5/9 Writing the configuration file (.env)"
cp "$APP_DIR/.env.example" "$ENV_FILE" || fail 4 "cannot create $ENV_FILE"
set_env APP_ENV production
set_env APP_DEBUG false
set_env APP_URL http://localhost:8080
set_env LOG_LEVEL warning
set_env DB_HOST localhost
set_env DB_DATABASE "$DB_NAME"
set_env DB_USERNAME "$DB_USER"
set_env DB_PASSWORD "$DB_PASS"
set_env MAIL_MAILER log
set_env MAIL_CAPTURE_DOMAINS ""
set_env FRONTEND_URL http://localhost:8080
chown root:www-data "$ENV_FILE"
chmod 640 "$ENV_FILE"
php "$APP_DIR/artisan" key:generate --force || fail 4 "could not generate the application key."
grep -q '^APP_KEY=base64:' "$ENV_FILE" || fail 4 "APP_KEY was not set in $ENV_FILE"
chown -R www-data:www-data "$APP_DIR/storage" "$APP_DIR/bootstrap/cache"
echo ".env written: owner root, group www-data, mode 640."

# ---- 6. Tables and test data ----
step "6/9 Creating tables and loading test data"
sudo -u www-data php "$APP_DIR/artisan" migrate --seed --force || fail 4 "migration or seeding failed."

# ---- 7. Public storage link ----
step "7/9 Creating the public storage link"
ln -s ../storage/app/public "$APP_DIR/public/storage" || fail 4 "could not create the storage link."
echo "public/storage -> $(readlink "$APP_DIR/public/storage")"

# ---- 8. Web server ----
step "8/9 Configuring Apache"
cat > "$SITE_FILE" <<'APACHE'
<VirtualHost *:80>
    ServerName localhost
    DocumentRoot /var/www/bethelgen/public
    DirectoryIndex index.html

    <Directory /var/www/bethelgen/public>
        Options -Indexes +FollowSymLinks
        AllowOverride None
        Require all granted

        RewriteEngine On

        # 0. Pass the login token header on to Laravel (Sanctum)
        RewriteCond %{HTTP:Authorization} .
        RewriteRule .* - [E=HTTP_AUTHORIZATION:%{HTTP:Authorization}]

        # 1. Real files and folders are served as they are
        RewriteCond %{REQUEST_FILENAME} -f [OR]
        RewriteCond %{REQUEST_FILENAME} -d
        RewriteRule ^ - [L]

        # 2. Backend paths go to Laravel
        RewriteRule ^(api|sanctum|broadcasting|storage)(/|$) index.php [L]

        # 3. Everything else is a React page
        RewriteRule ^ index.html [L]
    </Directory>

    ErrorLog ${APACHE_LOG_DIR}/bethelgen-error.log
    CustomLog ${APACHE_LOG_DIR}/bethelgen-access.log combined
</VirtualHost>
APACHE
echo "ServerName localhost" > /etc/apache2/conf-available/servername.conf
a2enmod rewrite > /dev/null
a2dissite 000-default > /dev/null
a2ensite bethelgen > /dev/null
a2enconf servername > /dev/null
apache2ctl configtest || fail 4 "the Apache configuration test failed."
systemctl restart apache2 || fail 4 "Apache did not restart."

# ---- 9. Final check ----
step "9/9 Checking that the portal responds"
for SERVICE in apache2 mariadb; do
    systemctl is-active --quiet "$SERVICE" || fail 5 "the $SERVICE service is not running."
    echo "Service $SERVICE: running"
done

HTTP_CODE=$(curl -s -o /dev/null -w '%{http_code}' http://localhost/)
[ "$HTTP_CODE" = "200" ] || fail 5 "the home page answered HTTP $HTTP_CODE (expected 200)."
echo "Home page: HTTP 200"

curl -s http://localhost/ | grep -q 'id="root"' || fail 5 "the home page is not the BethelGen portal."
echo "Home page: BethelGen portal found"

sudo -u www-data php "$APP_DIR/artisan" migrate:status > /dev/null 2>&1 \
    || fail 5 "Laravel cannot reach the database."
echo "Laravel to database: connected"

echo
echo "SUCCESS: BethelGen is installed and responding."
echo "Open http://localhost:8080 in the host computer's browser."
exit 0
