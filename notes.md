# Project Notes – What Went Wrong & How I Fixed It

## Next Step
- [x] Run the final demo, destroy everything with `terraform destroy`, and verify with `./verify-teardown.sh`.

---

## Why I Set Things Up This Way
* **Three Different Servers:**
  * `web-server` (`t3.micro`): Runs `vote` and `result` because both need internet access, and acts as my jump host for SSH.
  * `worker-server` (`t3.small`): Needs more RAM because building the .NET 10 worker crashes on `t3.micro`. Has zero open inbound ports.
  * `data-server` (`t3.micro`): Keeps Redis and PostgreSQL private so nobody from the internet can reach the database.
* **Security Groups Instead of IPs:** In the firewall rules, I used Security Group IDs instead of hardcoded IP addresses so the servers automatically trust each other.
* **Non-Root Users:** Every app runs under its own normal Linux user via `systemd` with `Restart=on-failure`, so if something crashes or the server reboots, it comes right back up.

---

## Problems I Ran Into & How I Fixed Them

### 1. Redis and PostgreSQL Blocked Connections From Other Servers
* **What happened:** Even though the AWS Security Groups were open on ports `6379` and `5432`, `vote` and `worker` kept getting `Connection refused`.
* **Why:** By default, Redis and PostgreSQL only listen to `127.0.0.1` (localhost) on their own machine.
* **How I fixed it:**
  * In `/etc/redis/redis.conf`: changed `bind` to listen on the private network and set `protected-mode no` (since the AWS Security Group already protects it).
  * In `postgresql.conf`: set `listen_addresses = '*'` and added our VPC network (`10.0.0.0/16`) to `pg_hba.conf`.
  * Restarted both services.

### 2. `vote` App Couldn't Use Port 80 Without Root
* **What happened:** `vote.service` failed to start when running as a normal user because Linux blocks non-root users from using ports below `1024`.
* **How I fixed it:** Added `AmbientCapabilities=CAP_NET_BIND_SERVICE` in the `systemd` service file so the non-root user can bind port `80` safely. (`result` uses port `8080`, so it worked without any extra setting.)

### 3. Apps Couldn't Find `redis` and `db`
* **What happened:** The services kept looping with `"Waiting for db"` because the code looks for hostnames called `redis` and `db` and the password `postgres`.
* **How I fixed it:** Passed the private IP of `data-server` and the database credentials using environment variables directly inside the `systemd` service files.

### 4. SSH Jump Host Connection Failed (`ProxyJump`)
* **What happened:** Trying to connect in one line with `ssh -J` failed with permission errors because the SSH key wasn't passed properly to the jump host.
* **How I fixed it:** Made a local `ssh_config` file in the repo using `ProxyJump votingapp-web`, `IdentitiesOnly yes`, and a separate `.known_hosts` file so rebuilding servers doesn't cause SSH host key warnings.

### 5. Making `deploy.sh` Run Cleanly Twice (Idempotent)
* **What happened:** Running `./deploy.sh` a second time failed when Linux users or folders already existed, or when `apt` was still busy right after a fresh server boot.
* **How I fixed it:** Added checks so users/folders are only created if they don't exist yet, waited for `cloud-init` and ran `apt-get update` first, and used `systemctl restart` so running the script twice never breaks anything.
