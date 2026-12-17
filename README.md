### Voting App (Cats & Dogs) on AWS using Terraform and systemd

This project deploys the **Cats & Dogs Voting App** (Python, .NET 10, Node.js, Redis, and PostgreSQL) onto three AWS EC2 servers web/worker/data using **Terraform**, **`systemd`**, and an automated **`deploy.sh`** script that can be safely run multiple times.

## 1. Architecture & Network Overview

The application runs across three EC2 instances inside a custom VPC (`10.0.0.0/16`) split into two subnets (one public, one private) to isolate the web frontends from internal processing and databases. The **web server** sits in the public subnet and also acts as an SSH jump host (`ProxyJump`) to reach the **worker** and **data** servers in the private subnet using SSH keys.

![AWS Distributed Voting App Architecture](architecture.png)

```
                         [ Internet / Users ]
                          │         │        │
            HTTP (:80)    │         │        │ SSH (:22, Bastion)
            HTTP (:8080)  ▼         ▼        ▼
┌─────────────────────────────────────────────────────────────────┐
│ Public Subnet (10.0.1.0/24)                                     │
│                                                                 │
│   ┌─────────────────────────────────────────────────────────┐   │
│   │ Web Server (t3.micro)                                   │   │
│   │  • vote.service   (Python / Flask)   -> Port 80         │   │
│   │  • result.service (Node.js)          -> Port 8080       │   │
│   └───────┬───────────────────────▲─────────────────────────┘   │
└───────────┼───────────────────────┼─────────────────────────────┘
            │ Redis (:6379)         │ PostgreSQL (:5432)
            │                       │
┌───────────┼───────────────────────┼─────────────────────────────┐
│ Private Subnet (10.0.2.0/24)      │ (Outbound via NAT Gateway)  │
│           ▼                       │                             │
│   ┌───────────────────────────────┴─────────────────────────┐   │
│   │ Data Server (t3.micro)                                  │   │
│   │  • redis-server.service (Queue)      -> Port 6379       │   │
│   │  • postgresql.service   (Database)   -> Port 5432       │   │
│   └───────▲───────────────────────▲─────────────────────────┘   │
│           │ Redis (:6379)         │ PostgreSQL (:5432)          │
│   ┌───────┴───────────────────────┴─────────────────────────┐   │
│   │ Worker Server (t3.small)                                │   │
│   │  • worker.service (.NET 10 Background Worker)           │   │
│   └─────────────────────────────────────────────────────────┘   │
└─────────────────────────────────────────────────────────────────┘
``` 

# Data Flow

1. Vote Submission (vote): Users cast their vote via http://<WEB_PUBLIC_IP>. The Flask app pushes the vote into Redis on the data-server.
2. Background Processing (worker): The .NET 10 worker continuously pops new votes from Redis and persists them into PostgreSQL.
3. Live Results (result): The Node.js app queries PostgreSQL and serves real-time vote counts on http://<WEB_PUBLIC_IP>:8080.

## 2. Prerequisites & Deployment Guide


# Prerequisites

• AWS CLI configured with valid credentials (aws configure)
• Terraform (>= 1.5)
• An AWS EC2 Key Pair placed in the project root (votingapp.pem with chmod 400)
• Standard CLI tools: bash, ssh, scp, and curl

## Step-by-Step Deployment

1. Provision the AWS infrastructure:bash
terraform -chdir=terraform init
terraform -chdir=terraform apply -auto-approve
Verwende Code mit Vorsicht.
2. Deploy all services automatically:bash
chmod +x deploy.sh
./deploy.sh
Verwende Code mit Vorsicht.
The script dynamically reads all IP addresses from terraform output, configures the instances in strict dependency order (data → worker → web) through the web server as a bastion host (ProxyJump), and runs a health check after each tier.
3. Access the application in your browser:
	• Vote frontend: http://<web_public_ip>
	• Results frontend: http://<web_public_ip>:8080
4. Tear down the infrastructure when finished:bash
terraform -chdir=terraform destroy -auto-approve


## 3. Design Decisions & Challenges Solved

• Instance Sizing (t3.small for Worker): Compiling and running the .NET 10 application (dotnet publish) exceeded the 1 GB memory limit of a t3.micro, causing Out-of-Memory failures. Upgrading the worker instance to t3.small (2 GB RAM) resolved the issue reliably.
• Binding Port 80 Without Root (setcap): Every service runs under a dedicated, unprivileged system user (vote, result, worker with /usr/sbin/nologin). Because Linux restricts ports below 1024 to root, setcap 'cap_net_bind_service=+ep' was applied to the virtual environment's Python binary so vote.service can bind port 80 safely.
• Least-Privilege Security Groups:
	• Only the web-server has a public IP and allows inbound traffic on ports 80, 8080, and 22 (SSH).
	• worker-server and data-server reside in a private subnet and accept SSH strictly via the web-server (ProxyJump).
	• The data-server allows inbound traffic on port 6379 (Redis) and port 5432 (PostgreSQL) exclusively from the web and worker security groups.
• Service-Specific Environment Variables: Each microservice expects different variable names (REDIS_HOST in Python/C#, DB_HOST in .NET, PG_HOST and PORT in Node.js), which are injected cleanly via the unit files stored in systemd/.
• Idempotency & Reboot Resilience: All systemd units are configured with Restart=on-failure and WantedBy=multi-user.target so every service recovers automatically after crashes or a full server reboot. deploy.sh stops running services before updating binaries to prevent file-lock conflicts.

## 4. Known Limitations & Potential Improvements

• Unencrypted HTTP: Traffic is currently served over plain HTTP (ports 80 and 8080). A production setup should use an Application Load Balancer (ALB) with HTTPS/TLS via AWS Certificate Manager (ACM).
• Flask Development Server: vote.service runs app.py directly using Flask's built-in server. For production workloads, it should be served using Gunicorn (already included in requirements.txt) behind a reverse proxy such as Nginx.
• Single-AZ & Backups: All instances run in a single Availability Zone without an Auto Scaling Group or automated PostgreSQL snapshots.
• Secrets Management: Database credentials are passed as environment variables inside the systemd unit files; in production, secrets should be fetched dynamically from AWS Secrets Manager or SSM Parameter Store.