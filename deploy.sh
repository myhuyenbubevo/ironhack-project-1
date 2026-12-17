#!/usr/bin/env bash
# deploy.sh: deploys the voting app on the three servers. Run it from the root of the repository after terraform apply.
#
# What a good deploy script does:
#   - strict mode (set -euo pipefail)
#   - the addresses come from `terraform output`, never typed by hand
#   - the order is: the data machine first, then the worker, then the web machine
#   - a health check after each tier, and a non-zero exit if anything fails
#   - idempotent: running it twice breaks nothing
#
# The application's code is in this repository (vote/, worker/, result/), and every server must run the same code.
set -euo pipefail
cd "$(dirname "$0")"

# ... your deployment goes here
# --- BLOCK 1: checking IPs automatically & noting ---
echo "=== 1/4 Pick IPs from Terraform ==="
WEB_IP=$(terraform -chdir=terraform output -raw web_public_ip)
WORKER_IP=$(terraform -chdir=terraform output -raw worker_private_ip)
DATA_IP=$(terraform -chdir=terraform output -raw data_private_ip)

rm -f .known_hosts
cat << EOF > ssh_config
Host votingapp-*
    User ubuntu
    IdentityFile $PWD/votingapp.pem
    IdentitiesOnly yes
    UserKnownHostsFile $PWD/.known_hosts
    StrictHostKeyChecking accept-new

Host votingapp-web
    HostName $WEB_IP

Host votingapp-worker
    HostName $WORKER_IP
    ProxyJump votingapp-web

Host votingapp-data
    HostName $DATA_IP
    ProxyJump votingapp-web
EOF

# --- BLOCK 2: create and configure Data-Server ---
echo "=== 2/4 config Redis & PostgreSQL on data server ==="
ssh -F ssh_config votingapp-data bash -s << EOF
set -euo pipefail
sudo apt-get update && sudo apt-get install -y redis-server postgresql

sudo sed -i "s/^bind .*/bind 127.0.0.1 ::1 $DATA_IP/" /etc/redis/redis.conf
sudo sed -i 's/^protected-mode yes/protected-mode no/' /etc/redis/redis.conf
sudo systemctl restart redis-server
sudo systemctl enable redis-server

PG_VER=\$(ls /etc/postgresql)
sudo sed -i "s/^#listen_addresses = 'localhost'/listen_addresses = '$DATA_IP'/" /etc/postgresql/\$PG_VER/main/postgresql.conf
sudo grep -q "10.0.0.0/16" /etc/postgresql/\$PG_VER/main/pg_hba.conf || echo "host all all 10.0.0.0/16 scram-sha-256" | sudo tee -a /etc/postgresql/\$PG_VER/main/pg_hba.conf
sudo -u postgres psql -c "ALTER USER postgres WITH PASSWORD 'postgres';"
sudo systemctl restart postgresql
sudo systemctl enable postgresql

redis-cli -h $DATA_IP ping
pg_isready -h $DATA_IP -U postgres
EOF

# --- BLOCK 3: configure Worker-Server ---
echo "=== 3/4 configure  Worker-Server (.NET Worker) ==="
scp -F ssh_config -r worker systemd/worker.service votingapp-worker:/home/ubuntu/

ssh -F ssh_config votingapp-worker bash -s << EOF
set -euo pipefail
dotnet --version 2>/dev/null | grep -q "^10\." || {
    curl -sSL https://dot.net/v1/dotnet-install.sh | sudo bash /dev/stdin --channel 10.0 --install-dir /usr/share/dotnet
    sudo ln -sf /usr/share/dotnet/dotnet /usr/bin/dotnet
}

sudo useradd --system --no-create-home --shell /usr/sbin/nologin worker || true
sudo mkdir -p /opt/worker
sudo systemctl stop worker || true
sudo dotnet publish /home/ubuntu/worker -c Release -o /opt/worker
sudo chown -R worker:worker /opt/worker

sed -i "s/__DATA_IP__/$DATA_IP/g" /home/ubuntu/worker.service
sudo cp /home/ubuntu/worker.service /etc/systemd/system/worker.service
sudo systemctl daemon-reload
sudo systemctl enable worker
sudo systemctl restart worker

sleep 2
sudo systemctl is-active --quiet worker
EOF

# --- BLOCK 4: configure Web-Server ---
echo "=== 4/4 configure Web-Server (Vote & Result) ==="
scp -F ssh_config -r vote result systemd/vote.service systemd/result.service votingapp-web:/home/ubuntu/

ssh -F ssh_config votingapp-web bash -s << EOF
set -euo pipefail
sudo apt-get update && sudo apt-get install -y python3-venv python3-pip nodejs npm libcap2-bin
sudo useradd --system --no-create-home --shell /usr/sbin/nologin vote || true
sudo useradd --system --no-create-home --shell /usr/sbin/nologin result || true

sudo mkdir -p /opt/vote
sudo cp -r /home/ubuntu/vote/* /opt/vote/
sudo python3 -m venv /opt/vote/venv
sudo /opt/vote/venv/bin/pip install -r /opt/vote/requirements.txt
sudo setcap 'cap_net_bind_service=+ep' \$(readlink -f /opt/vote/venv/bin/python)
sudo chown -R vote:vote /opt/vote

sudo mkdir -p /opt/result
sudo cp -r /home/ubuntu/result/* /opt/result/
sudo npm install --prefix /opt/result
sudo chown -R result:result /opt/result

sed -i "s/__DATA_IP__/$DATA_IP/g" /home/ubuntu/vote.service /home/ubuntu/result.service
sudo cp /home/ubuntu/vote.service /etc/systemd/system/vote.service
sudo cp /home/ubuntu/result.service /etc/systemd/system/result.service
sudo systemctl daemon-reload
sudo systemctl enable vote result
sudo systemctl restart vote result
EOF

sleep 3
curl -sf http://$WEB_IP > /dev/null
curl -sf http://$WEB_IP:8080 > /dev/null
echo "Done! Vote: http://$WEB_IP | Result: http://$WEB_IP:8080"
