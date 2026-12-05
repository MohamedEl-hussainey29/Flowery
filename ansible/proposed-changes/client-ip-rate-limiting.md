# Proposal: Fix Real Client IP Forwarding for API Gateway Rate Limiting

> **Status:** Static code analysis & proposal only — **not tested** on a live
> cluster.

## Findings from Source Code

1. `backend/src/Shared/Security/RateLimitPolicies.cs` only defines the policy
   name constant (`AdminLoginPerIp`); the gateway rate limiter lives in
   `backend/src/ApiGateway/Program.cs`.
2. In `backend/src/ApiGateway/Program.cs`:
   - `PerClientFixedWindow` partitions authenticated requests by JWT `sub` /
     `NameIdentifier`, and **anonymous requests** (including login/register on
     the `Auth` policy: `10 req / 60s`) by
     `context.Connection.RemoteIpAddress`.
   - **`ApiGateway` does NOT configure or call `app.UseForwardedHeaders()`.**
3. Downstream services (`IdentityService`, `OrdersService`,
   `AddressCartService`) **do** call `app.UseForwardedHeaders()`, but they call
   `options.KnownNetworks.Clear(); options.KnownProxies.Clear();` — meaning
   they trust **any** `X-Forwarded-For` header (spoofable if a client can
   supply arbitrary headers) and rely on YARP's default `X-Forwarded`
   transform.
4. `frontend/nginx.conf` proxies `/api/` to
   `http://api-gateway-cluster-ip-service:8080/api/`, setting `Upgrade`,
   `Connection`, and `Host`, but does **not** set `X-Forwarded-For` or
   `X-Forwarded-Proto`. (Nginx passes through an incoming `X-Forwarded-For`
   from ALB unchanged, without appending its own hop.)

## What `ApiGateway` Sees Today Under Each Ingress Topology

| Topology | `Connection.RemoteIpAddress` seen by Gateway | Effect on Anonymous Rate Limiter |
|---|---|---|
| **ALB default (`alb_route_api_directly: false`)**: Client -> ALB (`target-type: ip`) -> `frontend` nginx pod -> `api-gateway` | **`frontend` pod IP** | **Broken**: Every anonymous user shares one `10 req / 60s` Auth bucket (and `100 req / 60s` Default bucket). |
| **ALB direct (`alb_route_api_directly: true`)**: Client -> ALB (`target-type: ip`) -> `api-gateway` | **ALB ENI private IP(s)** | **Broken**: All anonymous traffic arriving via the same ALB ENI shares one bucket. |
| **`ingress-nginx` on AWS NLB (default)**: Client -> NLB -> kube-proxy -> `ingress-nginx` pod -> `api-gateway` | **`ingress-nginx` pod IP** (and without `externalTrafficPolicy: Local` or Proxy Protocol, even `ingress-nginx`'s `X-Forwarded-For` contains the EKS node IP!) | **Broken**: All anonymous users share the `ingress-nginx` pod IP bucket. |

## Proposed Fixes

### 1. `backend/src/ApiGateway/Program.cs`

Configure `ForwardedHeadersOptions` and register `app.UseForwardedHeaders()`
**before** `app.UseRateLimiter()` (and before `UseAuthentication()`):

```csharp
using System.Net;
using Microsoft.AspNetCore.HttpOverrides;

builder.Services.Configure<ForwardedHeadersOptions>(options =>
{
    options.ForwardedHeaders =
        ForwardedHeaders.XForwardedFor | ForwardedHeaders.XForwardedProto;
    // Trust ONLY the cluster VPC CIDR (ALB ENIs + VPC CNI pod IPs),
    // instead of clearing KnownNetworks completely. Read CIDR from config.
    options.KnownNetworks.Add(new IPNetwork(IPAddress.Parse("172.31.0.0"), 16));
    // Number of trusted proxies in front of ApiGateway:
    // 1 if alb_route_api_directly=true (ALB -> Gateway)
    // 2 if alb_route_api_directly=false AND frontend nginx appends XFF (ALB -> frontend -> Gateway)
    options.ForwardLimit = 2;
});
```

Place `app.UseForwardedHeaders();` at the very top of the middleware pipeline
(before `UseCors`, `UseAuthentication`, `UseRateLimiter`).

> **Note on YARP -> downstream services:** Verify YARP's default
> `X-Forwarded` request transform when `ApiGateway` receives `X-Forwarded-For`:
> YARP appends the immediate peer IP by default, which interacts with
> `ForwardLimit = 1` in `IdentityService` / `OrdersService` /
> `AddressCartService`. Test end-to-end with a real request and inspect
> `RemoteIpAddress` in both `ApiGateway` and `IdentityService`.

### 2. `frontend/nginx.conf` (when `alb_route_api_directly: false`)

Explicitly forward the client chain and protocol:

```nginx
    location /api/ {
        proxy_pass http://api-gateway-cluster-ip-service:8080/api/;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $http_x_forwarded_proto;
        proxy_cache_bypass $http_upgrade;
    }
```

### 3. If Using `ingress-nginx` on AWS NLB (`ingress_controller: nginx`)

By default, an NLB Service with `externalTrafficPolicy: Cluster` SNATs client
IPs to the EKS worker node IP before `ingress-nginx` sees them. To preserve the
real client IP at `ingress-nginx`, either:
- Set `controller.service.externalTrafficPolicy: Local` on the Helm chart
  (simple, no extra NLB config, ensures pods only receive traffic for nodes
  running a controller pod), **or**
- Enable NLB Proxy Protocol v2 annotation + `use-proxy-protocol: "true"` in
  `ingress-nginx` config.

### 4. Tighten `KnownNetworks` in Downstream Services

In `IdentityService`, `OrdersService`, and `AddressCartService`, replace
`KnownNetworks.Clear()` with the VPC / pod CIDR (loaded from configuration) so
clients cannot spoof `X-Forwarded-For` to bypass `AdminLoginPerIp` rate limits.
