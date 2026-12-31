# Saves Sartor's database to /backup, and keeps the newest $KEEP backups. With RESTORE, the name of a backup, it puts that
# one into the database instead. See "Backup and restore" in the README.
set -euo pipefail
umask 077
cd /backup

for _ in $(seq 60); do
  ! pg_isready --quiet || break
  sleep 5
done

list() { find . -maxdepth 1 -name 'sartor-*.dump' -printf '%f\n' | sort; }

if [ -n "${RESTORE:-}" ]; then
  if [ ! -f "$RESTORE" ]; then
    echo "There is no backup $RESTORE. There are:"
    list
    exit 1
  fi
  if [ "$(psql -Atc 'SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND pid <> pg_backend_pid()')" != 0 ]; then
    echo "Something is connected to the database. Scale the server to 0 first."
    exit 1
  fi
  # All or nothing: without COMMIT at the end, PostgreSQL undoes everything. The schema goes first, because the database
  # can have tables that are newer than the backup.
  {
    echo 'BEGIN; DROP SCHEMA public CASCADE; CREATE SCHEMA public;'
    pg_restore --no-owner --file=- "$RESTORE" && echo 'COMMIT;'
  } | PGOPTIONS='--client-min-messages=warning' psql --quiet --output=/dev/null --set=ON_ERROR_STOP=1
  echo "Restored $RESTORE"
  exit
fi

# What an interrupted backup left.
find . -maxdepth 1 -name '.sartor-*' -mmin +720 -delete
name=sartor-$(date -u +%Y%m%dT%H%M%SZ).dump
partial=.$name-$HOSTNAME
trap 'rm -f "$partial"' EXIT
pg_dump --format=custom --file="$partial"
# Reads it to the end.
pg_restore --file=/dev/null "$partial"
sync "$partial"
mv "$partial" "$name"
list | head -n "-$KEEP" | xargs -r rm --
echo "Saved $name. There are now:"
ls -lh sartor-*.dump
