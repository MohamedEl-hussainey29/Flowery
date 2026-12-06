# Automated E-Commerce Deployment Platform 🌸

Flowery is a floral e-commerce and delivery platform built with a React frontend and a .NET microservices backend. Its deployment platform uses Docker containers and Kubernetes, with Terraform for AWS infrastructure, Ansible for EKS configuration, Jenkins for CI/CD, and Prometheus and Grafana for monitoring and visualization.

## Contents

- [Project overview](#project-overview)
- [Project information](#project-information)
- [Team members](#team-members)
- [Work plan](#work-plan)
- [Roles and responsibilities](#roles-and-responsibilities)
- [Key performance indicators](#key-performance-indicators)
- [Architecture](#architecture)
- [Application components](#application-components)
- [Platform and DevOps components](#platform-and-devops-components)
- [Repository structure](#repository-structure)
- [Local development](#local-development)
- [Container images](#container-images)
- [AWS deployment lifecycle](#aws-deployment-lifecycle)
- [Configuration and secrets](#configuration-and-secrets)
- [Project files and shared drive](#project-files-and-shared-drive)

## Project overview

The platform supports the customer shopping experience and the operational workflows behind a flower delivery business:

- Browse and search a product catalog, categories, and featured products.
- Manage customer accounts, authentication, profiles, and saved addresses.
- Maintain shopping carts and submit orders.
- Create card checkout sessions through Stripe and process payment notifications.
- Manage order fulfillment, driver workflows, delivery status, and tracking.
- Provide administrative screens for catalog and order operations.

The frontend communicates with backend APIs through a single API Gateway. Backend services use HTTP for request-response operations and RabbitMQ events for asynchronous workflows. SQL Server stores service data, and Redis provides caching and fast shared state where needed.

## Project information

| Item | Details |
| --- | --- |
| **Project name** | Automated E-Commerce Deployment Platform — Flowery |
| **Project idea** | Build and deploy a floral e-commerce and delivery platform using a .NET microservices backend and React frontend, supported by containerization, Kubernetes orchestration, infrastructure as code, configuration automation, CI/CD, and monitoring. |
| **Instructor** | Eng. Ahmed Gamil |
| **Google Drive** | https://drive.google.com/drive/folders/1C7R901FUqOEPPbujV2Wn-dLfA9gJSrZd?usp=drive_link |

## Team members

| Team member | GitHub |
| --- | --- |
| Ahmed Osama | [@AhmedUsama29](https://github.com/AhmedUsama29) |
| Mohamed Walid | [@MohamedEl-hussainey29](https://github.com/MohamedEl-hussainey29) |
| Amr Nagy | [@AmrNagy74](https://github.com/AmrNagy74) |
| Mostafa Ahmed | [@mostafa-ahmed759](https://github.com/mostafa-ahmed759) |
| Ali Yasser | [@Ali-Dawood402](https://github.com/Ali-Dawood402) |
| Farouk Osman | [@Farouk-Osman](https://github.com/Farouk-Osman) |

## Work plan

The project work is organized into these stages:

1. **Requirements and design:** define user journeys, service boundaries, data ownership, deployment needs, and acceptance criteria.
2. **Application development:** build the storefront, API Gateway, identity, catalog, address/cart, order, and payment capabilities.
3. **Containerization and local integration:** package application components as Docker images and connect them with Docker Compose for local development.
4. **Cloud infrastructure:** use Terraform to describe the AWS networking, EKS, database, storage, IAM, and supporting resources.
5. **Cluster configuration and deployment:** use Ansible and Kubernetes manifests to configure the EKS environment and deploy application workloads.
6. **CI/CD automation:** use Jenkins to validate changes, build and publish versioned container images, and deploy them to the target environment.
7. **Monitoring and improvement:** collect metrics with Prometheus, visualize service and cluster health with Grafana, review KPIs, and refine reliability and performance.

## Roles and responsibilities

| Team member | Role / workstream | Responsibilities |
| --- | --- | --- |
| **Mohamed Walid** | Kubernetes | Prepare Kubernetes workloads and networking, including Deployments, Services, ConfigMaps, Secrets, and Ingress. |
| **Ahmed Osama** | Application development and Docker Compose | Develop the application components and organize their local multi-container environment with Docker Compose. |
| **Amr Nagy** | Jenkins CI/CD | Maintain the Jenkins pipeline for source checkout, validation, container image build and publishing, and deployment automation. |
| **Mostafa Ahmed** | Terraform | Define and manage AWS infrastructure as code, including the resources required by the EKS platform. |
| **Ali Yasser** | Ansible | Automate configuration of the EKS environment and related deployment prerequisites. |
| **Farouk Osman** | Prometheus and Grafana | Configure metrics monitoring and visualization for Kubernetes and application health. |

## Key performance indicators

The following are **target KPIs** for evaluating the platform. Targets should be reviewed against the team's workload and adjusted when a baseline is available; they are goals, not claims about measured results.

| KPI | Target | How it is measured |
| --- | --- | --- |
| **Deployment success rate** | At least 95% of deployment runs complete successfully over a rolling 20-run window. | Jenkins deployment results. |
| **Pipeline duration** | Complete a normal build, validation, and deployment within 15 minutes. | Jenkins stage and total run durations. |
| **Application availability** | At least 99% successful health-check availability over a 30-day period. | Prometheus health and availability metrics. |
| **API responsiveness** | Keep API p95 latency below 500 ms for agreed representative endpoints at the defined test load. | Prometheus request-duration metrics and load-test reports. |
| **Recovery time** | Restore service within 30 minutes after a detected deployment or workload failure. | Incident timestamps and recovery records. |
| **Automated validation** | Run the backend test suite on every delivery pipeline run; target at least 80% line coverage for core business logic. | Jenkins test reports and coverage reports. |
| **Observability coverage** | Provide dashboards for EKS workloads and all externally routed application services, including health and resource use. | Grafana dashboard review and Prometheus target status. |

KPI measurements should use a consistent observation period and workload profile. Record actual results separately from these target values.

## Architecture

```mermaid
flowchart LR
    Customer[Customer, Driver, Admin]
    Browser[React Frontend<br/>Nginx]
    Ingress[Ingress / Application Load Balancer]
    Gateway[API Gateway<br/>YARP]

    Identity[Identity Service]
    Catalog[Catalog Service]
    AddressCart[Address & Cart Service]
    Orders[Orders Service]
    Payment[Payment Service]

    SQL[(SQL Server<br/>service databases)]
    Redis[(Redis)]
    Rabbit[(RabbitMQ<br/>MassTransit events)]
    Stripe[Stripe]
    Firebase[Firebase services]
    SMTP[SMTP email provider]
    S3[(Amazon S3<br/>media storage)]

    Customer --> Browser
    Browser --> Ingress
    Ingress -->|Web pages| Browser
    Ingress -->|/api requests| Gateway
    Gateway --> Identity
    Gateway --> Catalog
    Gateway --> AddressCart
    Gateway --> Orders
    Gateway --> Payment

    Identity --> SQL
    Catalog --> SQL
    AddressCart --> SQL
    Orders --> SQL
    Payment --> SQL
    Identity --> Redis
    Catalog --> Redis
    AddressCart --> Redis
    Orders --> Redis

    Identity <--> Rabbit
    Catalog <--> Rabbit
    AddressCart <--> Rabbit
    Orders <--> Rabbit
    Payment <--> Rabbit

    Payment <--> Stripe
    Identity --> Firebase
    Identity --> SMTP
    Orders --> SMTP
    Catalog --> S3
```

The same application services can run locally with Docker Compose or as Kubernetes workloads. In AWS, EKS hosts the Kubernetes workloads; AWS networking and load-balancing resources provide external access to the application.

## Application components

### Frontend

The customer, driver, and admin user interfaces are implemented with React 19, TypeScript, and Vite. Nginx serves the production build and supports client-side routing for the single-page application. The frontend API client sends backend requests through the `/api` route exposed by the Gateway.

Key areas include:

- **Storefront and catalog:** home page, product/category browsing, search, filtering, and product details.
- **Customer account:** registration, sign-in, profile, saved addresses, cart, checkout, and order history.
- **Order tracking:** order progress and delivery status views.
- **Driver portal:** driver onboarding and delivery workflow screens.
- **Admin studio:** operational views for catalog and order management.

### API Gateway

The ASP.NET Core API Gateway uses YARP to route external API requests to the backend services. It is the common API entry point and centralizes cross-cutting concerns such as routing, CORS, rate limiting, and health endpoints.

### Backend microservices

| Service | Main responsibilities | Supporting integrations |
| --- | --- | --- |
| **Identity Service** | Accounts, authentication, authorization, JWTs, OTP, profiles, and driver identity workflows. | SQL Server, Redis, RabbitMQ, Firebase, and SMTP. |
| **Catalog Service** | Products, categories, product discovery, catalog administration, and catalog-related events. | SQL Server, Redis, RabbitMQ, and media storage. |
| **Address & Cart Service** | Customer addresses, coverage/geocoding workflows, and shopping cart operations. | SQL Server, Redis, RabbitMQ, Catalog Service, and geocoding provider. |
| **Orders Service** | Order creation, order lifecycle, fulfillment, delivery tracking, and payment coordination. | SQL Server, Redis, RabbitMQ, Catalog, Address & Cart, Payment, and SMTP. |
| **Payment Service** | Stripe Checkout session creation, payment attempt records, and Stripe webhook handling. | SQL Server, Stripe, and RabbitMQ. |

The backend targets .NET 8 and uses Entity Framework Core for SQL Server persistence. Shared contracts, authentication helpers, events, and common infrastructure code are located in `backend/src/Shared`.

### Data and integration services

- **SQL Server:** relational persistence. Each service uses its own database/connection string to keep service data ownership separate.
- **Redis:** cache and fast-access state used by application workflows.
- **RabbitMQ and MassTransit:** asynchronous event transport between services. Events allow workflows such as catalog updates, order status changes, and payment outcomes to be processed without coupling every operation to a synchronous call.
- **Stripe:** hosted card checkout and payment event integration.
- **Firebase:** identity-related push notification integration.
- **SMTP:** transactional email delivery.
- **Amazon S3:** object storage for catalog and other application media in the cloud architecture.

## Platform and DevOps components

### Docker and Docker Compose

Each application component has a Docker image. Docker Compose provides a local multi-container environment for the frontend, Gateway, backend services, SQL Server, Redis, RabbitMQ, and local Stripe webhook forwarding. The root `docker-compose.yml` includes the backend Compose definition and adds the frontend.

### Kubernetes on Amazon EKS

Kubernetes runs the frontend, API Gateway, and backend services as separate workloads. Deployments manage stateless application replicas; Services provide stable in-cluster networking; ConfigMaps and Secrets supply runtime configuration; Ingress routes web traffic to the frontend and API traffic to the Gateway.

The Kubernetes manifests also define the supporting application components and SQL Server StatefulSet/PersistentVolumeClaim for the Kubernetes-based environment. In AWS, the database architecture can use Amazon RDS instead of running SQL Server as a workload.

### Terraform

Terraform defines the AWS infrastructure used by the platform, including:

- VPC and subnet discovery/tagging for the cluster and load balancer.
- Amazon EKS cluster and managed worker node group.
- Amazon RDS for SQL Server and its network access rules.
- Private Amazon S3 media bucket and encryption settings.
- IAM roles and policies for application access, the AWS Load Balancer Controller, and Jenkins.
- Jenkins EC2 host and instance profile.
- Optional ACM certificate resources for a configured domain.

Terraform variables are documented in `terraform/variables.tf`; `terraform/terraform.tfvars.example` shows the input format. Real account values and credentials should be supplied privately and never committed.

### Ansible

Ansible automates configuration of the EKS deployment environment after the AWS infrastructure is provisioned. Its role is to make cluster setup repeatable, including the required Kubernetes integrations, deployment prerequisites, and environment configuration used by Flowery workloads.

### Jenkins CI/CD

Jenkins automates the delivery pipeline. A pipeline can check out the repository, provide credentials through Jenkins Credentials, run backend checks, build the frontend and backend Docker images, push versioned images to Docker Hub or another registry, and deploy the selected image versions to EKS.

Image tags should identify a specific source revision for repeatable deployments. Credentials for the container registry, AWS access, Stripe, Firebase, SMTP, and application secrets belong in Jenkins Credentials or an appropriate secrets manager, not in the repository.

### Prometheus and Grafana

- **Prometheus** collects and stores time-series metrics from Kubernetes and instrumented application components. Metrics can cover workload health, resource usage, request behavior, and service dependencies.
- **Grafana** visualizes Prometheus metrics through dashboards for cluster, workload, and application health. It can also present alerting views based on configured Prometheus data sources and alert rules.

Together they provide operational visibility into the cluster and Flowery services. Logs remain a separate signal and can be integrated with a log aggregation system if required.

## Repository structure

```text
.
├── backend/
│   ├── src/
│   │   ├── ApiGateway/                 # YARP API Gateway
│   │   ├── Services/
│   │   │   ├── IdentityService/        # Authentication and identity
│   │   │   ├── CatalogService/         # Products and catalog
│   │   │   ├── AddressCartService/     # Addresses and shopping carts
│   │   │   ├── OrdersService/          # Orders and delivery workflow
│   │   │   └── PaymentService/         # Stripe checkout and webhooks
│   │   └── Shared/                     # Shared contracts and infrastructure
│   ├── tests/                          # Backend test projects
│   ├── docker-compose.yml              # Backend and local infrastructure
│   └── docker-compose.override.yml     # Local development overrides
├── frontend/                           # React/TypeScript application
│   ├── src/
│   ├── Dockerfile
│   └── nginx.conf
├── k8s/                                # Kubernetes workload and service manifests
├── terraform/                          # AWS infrastructure as code
│   ├── k8s/                            # EKS ingress/controller helper assets
│   └── *.tf                            # EKS, network, RDS, S3, IAM, Jenkins, ACM
├── jenkins/
│   └── Jenkinsfile                     # CI/CD pipeline definition
├── docker-compose.yml                  # Full-stack local orchestration
└── README.md
```

## Local development

### Prerequisites

- Docker Desktop with Docker Compose and WSL integration, or Docker Engine with Compose.
- Node.js 20 or later for frontend development.
- .NET 8 SDK for running or building backend services outside containers.
- Local environment values for integrations that require credentials.

### Run the full stack with Docker Compose

Create the local environment file from the example and provide the values required by the services:

```bash
cp backend/.env.example backend/.env
```

Keep real credentials private. Start the application from the repository root:

```bash
docker compose up -d --build
```

The frontend is served at `http://localhost:5173` and the API Gateway is exposed at `http://localhost:5000`. Local infrastructure ports are defined in `backend/docker-compose.yml` and can be changed through environment variables.

To stop the stack:

```bash
docker compose down
```

To stop the stack and remove its named local volumes (including local database and broker data):

```bash
docker compose down -v
```

### Run the frontend separately

Start the backend infrastructure and services with Compose, then run the frontend development server:

```bash
cd frontend
npm ci
npm run dev
```

Create a production frontend build with:

```bash
npm run build
```

### Run backend tests

From the repository root:

```bash
dotnet test backend/FlowersApp.slnx --configuration Release
```

## Container images

The .NET Dockerfiles use the `backend` directory as their build context so the service projects can copy `src/Shared`. For example, from the repository root:

```bash
docker build -t <registry-user>/flowery-identity:latest \
  -f backend/src/Services/IdentityService/Dockerfile backend
```

The frontend image is built from its own directory:

```bash
docker build -t <registry-user>/flowery-frontend:latest ./frontend
```

Publish images by authenticating to the chosen registry, then pushing each image tag. Kubernetes Deployments reference these registry image names. Prefer immutable tags (for example, a Git commit SHA or release version) for deployment and rollback tracking.

## AWS deployment lifecycle

The cloud delivery flow is organized as follows:

1. **Provision infrastructure with Terraform:** create the AWS networking, EKS cluster, worker capacity, RDS database, S3 bucket, IAM roles, and supporting resources.
2. **Configure the EKS environment with Ansible:** apply repeatable cluster integrations and deployment configuration.
3. **Build and publish container images with Jenkins:** check out a source revision, run the pipeline checks, build images, and push tagged artifacts to a container registry.
4. **Deploy application workloads to EKS:** apply Kubernetes configuration for namespaces, Secrets, ConfigMaps, Deployments, Services, and Ingress.
5. **Expose the application:** use the AWS load-balancing integration and DNS/TLS configuration to route browser and API traffic.
6. **Observe operations:** use Prometheus metrics and Grafana dashboards to inspect cluster and application behavior.

To connect `kubectl` to an EKS cluster after it has been created, use the AWS CLI with the cluster's region and name:

```bash
aws eks update-kubeconfig --region <aws-region> --name <eks-cluster-name>
kubectl get nodes
```

## Configuration and secrets

Application configuration is supplied through environment variables, Kubernetes ConfigMaps, and Kubernetes Secrets. Typical non-sensitive settings include service URLs, database names, issuer/audience values, and feature flags. Sensitive values include database passwords, JWT signing keys, RabbitMQ credentials, Stripe keys, SMTP credentials, geocoding API keys, and Firebase service-account data.

- Do not commit `.env`, Terraform state, service-account JSON files, kubeconfig files, or real credentials.
- Store cloud and CI/CD credentials in AWS IAM/Secrets Manager and Jenkins Credentials where appropriate.
- Use Kubernetes Secrets or an external secrets integration for runtime credentials; restrict their access with IAM/RBAC.
- Configure Stripe success/cancel URLs and webhook endpoints for the environment where the application is running.
- Keep local development settings separate from cloud deployment settings.

## Project files and shared drive

| Path | Purpose |
| --- | --- |
| `backend/src/ApiGateway/` | API Gateway source, YARP routing, and gateway configuration. |
| `backend/src/Services/` | Identity, Catalog, Address & Cart, Orders, and Payment microservices. |
| `backend/src/Shared/` | Shared backend contracts, events, security, and infrastructure code. |
| `backend/tests/` | Backend unit and integration test projects. |
| `frontend/` | React application, static assets, Nginx configuration, and frontend Dockerfile. |
| `k8s/` | Kubernetes Deployments, Services, Ingress, ConfigMap, and SQL Server storage manifests. |
| `terraform/` | Terraform definitions for AWS infrastructure, EKS, RDS, S3, IAM, Jenkins, and ACM. |
| `terraform/k8s/` | EKS load-balancer controller installation helper and Ingress configuration. |
| `jenkins/Jenkinsfile` | Jenkins pipeline definition for validation and container image delivery. |
| `docker-compose.yml` | Local full-stack orchestration entry point. |
| `backend/docker-compose.yml` | Backend services and local infrastructure orchestration. |

### Shared Google Drive

https://drive.google.com/drive/folders/1C7R901FUqOEPPbujV2Wn-dLfA9gJSrZd?usp=sharing



