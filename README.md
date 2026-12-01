<!-- SPDX-License-Identifier: Apache-2.0 -->
# Knoggin on AWS

A Terraform and OpenTofu module that runs [Knoggin](https://github.com/knoggin-memory/knoggin),
a memory server for AI agents, in one AWS region. It is built for a server whose users
must not see each other's memories: every user gets a container of their own, with no
AWS identity and no route to the other containers.

## What it builds

- A VPC of its own (it never takes an existing one): two private subnets, two public
  subnets that hold only the load balancer and one NAT gateway, gateway endpoints for S3
  and DynamoDB, and every security group rule.
- A DNS firewall on that VPC that answers only names under `amazonaws.com`, the internal
  zone `<name>.internal`, the host of `auth_issuer`, `api.workos.com` when the WorkOS key
  is set, and the names in `dns_allow`.
- Two routers on Fargate behind an Application Load Balancer with an HTTPS listener, and
  the internal name `router.<name>.internal` the user containers reach them by.
- The user containers, one ECS task each, on shared hosts or on Fargate (below).
- A DynamoDB table for the state database, with point-in-time recovery.
- A KMS key, the master key, that only the router may use, and only for store keys.
- An S3 bucket for the encrypted snapshots, with a bucket policy of denies only: the
  router can never delete or overwrite a snapshot, the lifecycle task can never read one,
  and neither can change the bucket's settings.
- A lifecycle task every 10 minutes that thins snapshots and erases deleted stores.
- IAM roles for each part, and one CloudWatch log group per role, kept 30 days.

The module makes no secret. You make the few Knoggin needs in Secrets Manager, and the
module gives the routers' execution role the right to read those entries only.

## Versions

| Module | Knoggin | Image digest |
| --- | --- | --- |
| 0.1.0 | 0.1.0 | not released yet |

The module's MAJOR.MINOR follows the Knoggin version it is made for; its PATCH is the
module's own. Use the image digest of your module version's row. The module needs
Terraform or OpenTofu 1.8 or newer and the `hashicorp/aws` provider 6.73 or newer
within 6.x.

## Shared hosts or Fargate

`user_compute` says where every user container runs. Choose at the first apply: moving a
running deployment from one to the other means stopping every container first.

| | `"ec2"` (default) | `"fargate"` |
| --- | --- | --- |
| Where | Graviton4 hosts in an Auto Scaling group, shared by many users | One Fargate task per container, each in its own microVM |
| Network | One network interface per container (`awsvpcTrunking` is turned on for the region) | One network interface per task |
| CPU | A share of the host's | `user_task_cpu`: 256, 512 (default) or 1024 units, a hard cap |
| Memory | `container_memory_mib` (default 1536) | `container_memory_mib`, one of the sizes Fargate offers for `user_task_cpu`; 2048 is a good choice |
| Most containers at once | `max_hosts` times the containers that fit on one host | `max_containers`, required |
| Its variables | `instance_type`, `min_hosts`, `max_hosts`, `containers_per_host` | `user_task_cpu`, `max_containers` |

On shared hosts the module knows how many containers fit on `m8g.large`, `m8g.xlarge`
(the default) and `m8g.2xlarge`; for another type, set `containers_per_host`. On Fargate
the module adds a user execution role, which pulls the image and writes the logs, and
interface endpoints for ECR and CloudWatch Logs, so the containers still reach nothing
outside the VPC.

A combination that does not fit fails at plan, with a message that names the fix.

## First apply

You need Terraform or OpenTofu, the AWS CLI, `crane` and `cosign`, Docker, an ACM
certificate for your host name in the deployment's region, and an OpenID Connect sign-in
provider with a web application whose redirect address is `https://<host>/auth/callback`.

1. **Verify the image** (below), then copy it into an ECR repository of the
   deployment's account and region. The containers can pull from nowhere else. `crane`
   keeps the digest:

   ```sh
   aws ecr create-repository --repository-name knoggin --image-tag-mutability IMMUTABLE
   aws ecr get-login-password | crane auth login <account>.dkr.ecr.<region>.amazonaws.com -u AWS --password-stdin
   crane copy ghcr.io/knoggin-memory/knoggin@sha256:<digest> <account>.dkr.ecr.<region>.amazonaws.com/knoggin:<version>
   ```

   `image` is then `<account>.dkr.ecr.<region>.amazonaws.com/knoggin@sha256:<digest>`.

2. **Make the secrets.** Four Secrets Manager entries, filled by hand so that no secret
   value sits in the state. Each value goes through a file only you can read:

   ```sh
   umask 077
   mkdir knoggin-secrets && cd knoggin-secrets
   openssl rand -base64 32 > internal_secret
   docker run --rm --user "$(id -u):$(id -g)" -v "$PWD:/out" ghcr.io/knoggin-memory/knoggin@sha256:<digest> \
     admin internal-cert --out-dir /out
   printf 'Web client secret: '; read -rs s; printf '%s' "$s" > web_client_secret; unset s; echo
   aws secretsmanager create-secret --name knoggin/internal-secret --secret-string file://internal_secret
   aws secretsmanager create-secret --name knoggin/internal-cert --secret-string file://internal_cert.pem
   aws secretsmanager create-secret --name knoggin/internal-key --secret-string file://internal_key.pem
   aws secretsmanager create-secret --name knoggin/web-client-secret --secret-string file://web_client_secret
   cd .. && rm -r knoggin-secrets
   ```

   Keep the entries on the account's default key, `aws/secretsmanager`: the routers'
   execution role may use no other. With AuthKit, a fifth entry with the WorkOS API key,
   passed as `workos_api_key_secret_arn`, lets Knoggin remove a person within a minute of
   their deletion in WorkOS.

3. **Check your sign-in provider's hosts.** If it serves its keys or its token endpoint
   from another host than the issuer's, put that host in `dns_allow`:

   ```sh
   curl -s <issuer>/.well-known/openid-configuration | jq -r '.jwks_uri, .token_endpoint'
   ```

4. **Apply.** [`examples/complete`](examples/complete) is a whole configuration; copy
   it, fill in `terraform.tfvars` from `terraform.tfvars.example`, and set its module
   `source` to `knoggin-memory/knoggin/aws` with the `version` you chose:

   ```hcl
   module "knoggin" {
     source  = "knoggin-memory/knoggin/aws"
     version = "~> 0.1.0"

     name                       = "knoggin"
     region                     = "eu-west-1"
     public_url                 = "https://memory.example.com"
     certificate_arn            = "<ACM certificate ARN>"
     image                      = "<account>.dkr.ecr.eu-west-1.amazonaws.com/knoggin@sha256:<digest>"
     auth_issuer                = "https://auth.example.com"
     auth_web_client_id         = "<client ID>"
     auth_web_client_secret_arn = "<ARN>"
     internal_secret_arn        = "<ARN>"
     internal_cert_arn          = "<ARN>"
     internal_key_arn           = "<ARN>"
     admin_subjects             = ["<your sign-in subject>"]
     allowed_email_domains      = ["example.com"]
   }
   ```

   ```sh
   terraform init && terraform apply    # or: tofu init && tofu apply
   ```

5. **Point your host name** at the output `load_balancer_dns_name`, open
   `https://<host>` and sign in. Agents connect to `https://<host>/mcp`.

Who may sign in: set `allowed_emails` or `allowed_email_domains`, or
`open_sign_up = true` for everyone your provider admits. The plan fails with neither or
both, as the router would refuse to start. A domain list is only as strict as the
domain.

The other settings have defaults: `pool_target` (2), `retention_days` (7),
`stored_bytes_per_user` and `stored_bytes_per_shared_app` (256 MiB each; 0 turns a cap
off), `key_max_days` (365), `max_containers_per_user` (6, a user's own container and five
shared apps; 0 turns the bound off, 1 is refused) and `undelete_days` (0, below). A
Knoggin setting with no variable of its own goes in `router_env`, as its `KNOGGIN_*`
environment variable; a name the module sets itself is refused. Its values sit in plain
text in the task definition and the state, so never put a secret there. If you run a
changed version of Knoggin, set `KNOGGIN_SOURCE_URL` there to where its source is.

## Read before you apply

- **The DNS firewall covers the whole VPC.** Anything else you run in it can look up only
  the same names.
- **The S3 endpoint lets through only this deployment's bucket**, for the router's and
  the lifecycle task's roles, and the registry's layer bucket. Nothing in the VPC reaches
  another bucket.
- **The load balancer keeps no access logs**, because a request line can carry a search
  text or a one-time code. Keep them off, and keep any proxy of your own in front of it
  from logging request lines too.
- **`undelete_days`** (0 to 30) turns bucket versioning on: a deleted snapshot stays as
  an old version for that many days, up to one more, readable only with operator
  credentials. So does a forgotten memory or an erased store. S3 cannot make a bucket
  unversioned again: once this is above 0, an apply with 0 fails and also removes the
  rule that expires old versions, so they stay. Apply 1 or more to put the rule back,
  and use 1, not 0, to shorten the window.
- **Whoever controls the account can read every store**: anyone who may change the master
  key's policy, the routers' role or their task definition. Give those rights only to the
  people who run Knoggin.

## Upgrading

Copy the image of the new module version's row into ECR (step 1), set `image` to it,
and apply. The routers roll over one at a time; running containers keep their build
until they park.

## Verifying the image

The Knoggin image is signed, and carries a build attestation, by the Knoggin
repository's release workflow:

```sh
cosign verify ghcr.io/knoggin-memory/knoggin@sha256:<digest> \
  --certificate-identity https://github.com/knoggin-memory/knoggin/.github/workflows/release.yml@refs/heads/main \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
gh attestation verify oci://ghcr.io/knoggin-memory/knoggin@sha256:<digest> --repo knoggin-memory/knoggin \
  --cert-identity https://github.com/knoggin-memory/knoggin/.github/workflows/release.yml@refs/heads/main
```

The digest must be the one in the version table.

## Removing a deployment

1. Empty the snapshot bucket (the output `bucket_name`), every version of every object
   if `undelete_days` was ever above 0: a bucket with objects in it cannot be deleted.
2. Run `terraform destroy` (or `tofu destroy`). The DNS firewall's association has
   mutation protection on; if the destroy stops there, turn it off and run the destroy
   again:

   ```sh
   aws route53resolver list-firewall-rule-group-associations --query 'FirewallRuleGroupAssociations[?Name==`<name>`].Id'
   aws route53resolver update-firewall-rule-group-association --firewall-rule-group-association-id <id> --mutation-protection DISABLED
   ```

3. The master key is not deleted at once: KMS waits 30 days, and
   `aws kms cancel-key-deletion` brings it back until then. After that, every snapshot
   it protected is unreadable for good.
4. The Secrets Manager entries and the ECR repository are yours: delete them by hand.

Licensed under the Apache License 2.0 ([`LICENSE`](LICENSE)). Report security issues as
[`SECURITY.md`](SECURITY.md) describes. Contributions: [`CONTRIBUTING.md`](CONTRIBUTING.md).
