# AWS Voting App on Three Servers

This project runs a distributed voting web app (Cats vs. Dogs) across three separate AWS servers. Everything is built with **Terraform**, installed and configured automatically with a Bash script (**`deploy.sh`**), and kept running with **`systemd`**—without using Docker.

* **Student Handle:** `my` (automatically detected via `.lab/handle.sh`)
* **AWS Region:** `us-east-1`

---

## Architecture Diagram

![AWS Distributed Voting App Architecture](AWS_Architecture.jpg)

### How a Vote Travels Through the App
1. **Vote Page (`vote.service` – Python/Flask, Port 80):** A user opens the web page in their browser and clicks Cats or Dogs.
2. **Waiting Line (`redis-server.service` – Redis, Port 6379):** The vote app puts the vote into Redis so it doesn't get lost.
3. **Background Worker (`worker.service` – .NET 10):** The worker constantly checks Redis, grabs new votes, and saves them into the database.
4. **Database (`postgresql.service` – PostgreSQL, Port 5432):** Stores all the votes safely on disk.
5. **Results Page (`result.service` – Node.js, Port 8080):** Reads the vote totals from PostgreSQL every second and shows them live in the browser.

---

## Servers & Firewall Rules (Security Groups)

All three servers live inside a custom VPC (`10.0.0.0/16`). Only the `web-server` is in the public subnet; the other two are hidden in the private subnet and use a **NAT Gateway** to download updates safely.

| Server | Instance Type | Subnet | Services Running | Allowed Inbound Traffic (Firewall) |
| :--- | :--- | :--- | :--- | :--- |
| **`web-server`** | `t3.micro` | Public (`10.0.1.0/24`) | `vote` (80), `result` (8080) | Ports `80` & `8080` from anywhere; Port `22` (SSH) **only from my IP** (acts as Jump Host) |
| **`worker-server`** | `t3.small` | Private (`10.0.2.0/24`) | `worker` (.NET 10) | Port `22` (SSH) **only from `web-server`** Security Group (no other open ports) |
| **`data-server`** | `t3.micro` | Private (`10.0.2.0/24`) | `redis` (6379), `postgres` (5432) | Ports `6379` & `5432` **only from `web` & `worker`** Security Groups; SSH from `web-server` |

### Why These Choices?
* **`t3.small` for Worker:** Compiling the .NET 10 worker takes a lot of memory and crashes on `t3.micro`, so it gets `t3.small`.
* **Security Group Rules:** Instead of hardcoding IP addresses, the firewall rules point directly to Security Group IDs.
* **Security Best Practices:** IMDSv2 is required on all servers, SSH keys are kept out of Git, and all app services run as non-root Linux users with `Restart=on-failure`.

---

## Repository Structure

```text
├── docs/              # Architecture diagram (architecture.png)
├── healthchecks/      # Scripts to verify services are running
├── result/            # Node.js results web app (Port 8080)
├── systemd/           # systemd service files for vote, result, and worker
├── terraform/         # AWS infrastructure code (VPC, subnets, EC2, Security Groups, S3 state)
├── vote/              # Python/Flask voting web app (Port 80)
├── worker/            # .NET 10 background worker
├── deploy.sh          # Automated setup & deployment script
└── verify-teardown.sh # Checks that no AWS resources or secrets are left behind
```

---

## Step 1: Build the AWS Infrastructure (Terraform)

1. Check that my handle is detected properly:
   ```bash
   ./.lab/handle.sh
   ```
2. Go into the `terraform` folder, initialize Terraform (with S3 remote state and locking), and create the servers using my current public IP for SSH:
   ```bash
   cd terraform
   terraform init
   terraform apply -var="my_ip=\$(curl -s https://amazonaws.com)/32"
   cd ..
   ```
   *(Terraform automatically saves the private SSH key as `votingapp.pem` in the main folder.)*

---

## Step 2: Deploy & Start the Services

Run the deployment script from the root folder. It reads the server IPs from `terraform output`, configures the `data-server` first, then the `worker-server`, and finally the `web-server` through the jump host:

```bash
./deploy.sh
```
*(The script is idempotent, meaning I can run it multiple times safely without breaking anything.)*

### Open the App in the Browser
* **Vote App:** `http://<WEB_SERVER_PUBLIC_IP>:80`
* **Results App:** `http://<WEB_SERVER_PUBLIC_IP>:8080`

---

## Step 3: Connect to Private Servers via SSH

Because `worker-server` and `data-server` have no public IP, I connect to them through `web-server` (`ProxyJump`) using a local `ssh_config` file:

```ssh-config
Host votingapp-*
    User ubuntu
    IdentityFile ./votingapp.pem
    IdentitiesOnly yes
    UserKnownHostsFile ./.known_hosts
    StrictHostKeyChecking accept-new

Host votingapp-web
    HostName <WEB_PUBLIC_IP>

Host votingapp-worker
    HostName <WORKER_PRIVATE_IP>
    ProxyJump votingapp-web

Host votingapp-data
    HostName <DATA_PRIVATE_IP>
    ProxyJump votingapp-web
```

Log in to any server with:
```bash
ssh -F ssh_config votingapp-web
ssh -F ssh_config votingapp-worker
ssh -F ssh_config votingapp-data
```

---

## Step 4: Destroy Everything (Teardown)

When finished, destroy all AWS resources so there are no ongoing costs (especially from the NAT Gateway and EC2 instances):

```bash
cd terraform
terraform destroy -var="my_ip=\$(curl -s https://amazonaws.com)/32"
cd ..
```

Remove local SSH keys and temporary files:

```bash
rm -rf .secrets/ votingapp.pem .known_hosts
```

Verify that the AWS account and local folder are completely clean:

```bash
./verify-teardown.sh
```
buvo@LAPTOP-HJM98DG3:~/ironhack-project-1$ ./verify-teardown.sh
Checking account 686699774218, region us-east-1
Your handle: my
PASS  no running or stopped EC2 instance tagged Project=votingapp and student=my
PASS  no NAT Gateway left (they bill every hour)
PASS  no Elastic IP tagged Project=votingapp
PASS  no VPC tagged Project=votingapp
PASS  no Route 53 private zone of yours (Project=votingapp, student=my) left
PASS  no DHCP options set tagged Project=votingapp
PASS  no key pair tagged Project=votingapp and student=my
PASS  no EBS volume tagged Project=votingapp and student=my
PASS  nothing else tagged Project=votingapp and student=my is left (any type, any service)
PASS  no private key (*.pem) or .secrets/ folder left in this repository

TEARDOWN VERIFIED (10/10) in account 686699774218
