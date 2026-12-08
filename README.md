# Terraform AWS CI/CD Pipeline

A portfolio demonstration of infrastructure as code, automated application quality gates and controlled EC2 deployments. The application is intentionally small; the focus is the delivery infrastructure.

## Architecture

```mermaid
flowchart LR
    T[Terraform] -. provisions .-> P[AWS CodePipeline]
    G[GitHub main] --> P --> B[CodeBuild: lint, audit, pytest, coverage]
    B -->|pass| A[Manual approval] --> D[CodeDeploy] --> E[EC2: systemd FastAPI]
    B -->|fail| F[Deployment blocked]
    E --> H[Health check]
    H -->|failure| R[Rollback to last successful revision]
```

GitHub Actions also runs application checks and Terraform validation on pushes and pull requests. AWS CodeBuild independently repeats application checks before deployment. Reports are published to CodeBuild; build logs go to CloudWatch.

## Run locally

Requires Python 3.11 and Git.

```bash
python -m venv .venv
# Linux/macOS: source .venv/bin/activate
# Windows PowerShell: .venv\Scripts\Activate.ps1
python -m pip install -r requirements-dev.txt
ruff check app tests
pip-audit -r requirements.txt
python -m pytest --cov=app --cov-fail-under=80
python -m uvicorn app.main:app --reload
```

Visit `http://127.0.0.1:8000/docs`, `/health`, or `/total?price=10&quantity=3`. The total endpoint validates non-negative integer prices and positive quantities. Seven tests cover valid input, invalid input and health.

## Deploy to AWS

Prerequisites: Terraform >=1.6, AWS CLI credentials with provisioning permissions, a VPC and public subnet with internet access in eu-west-1, and a GitHub repository with this code on main. Create an AWS CodeConnections GitHub connection in the same region and complete the GitHub authorization in the AWS console. Restrict the GitHub App installation to this repository. The connection is an explicit prerequisite, not created by this project.

1. Push this project to GitHub.
2. In `terraform/`, copy `terraform.tfvars.example` to `terraform.tfvars` and fill in your connection ARN, VPC ID and subnet ID.
3. Run:

```bash
terraform init
terraform fmt
terraform validate
terraform plan -out=demo.tfplan
terraform apply demo.tfplan
```

4. Wait for EC2 bootstrapping to finish before approving the first deployment. Via Systems Manager Session Manager, check `sudo cloud-init status --wait` and `sudo systemctl status codedeploy-agent`. If necessary rerun the failed pipeline after bootstrap.
5. Open CodePipeline, review CodeBuild reports and approve the deployment. GitHub changes to main trigger later runs.
6. In an SSM session on the instance, run `curl -fsS http://127.0.0.1:8000/health` and `sudo systemctl status pipeline-demo`. The API deliberately listens on localhost; no inbound security group rules or SSH keys are needed. For local browsing, use SSM port forwarding if the Session Manager plugin is installed:

```bash
aws ssm start-session --target INSTANCE_ID --document-name AWS-StartPortForwardingSession --parameters '{"portNumber":["8000"],"localPortNumber":["8000"]}' --region eu-west-1
```

## Demonstrate quality gates and rollback

- Change a test expectation to an incorrect value on a test branch: GitHub Actions must fail. In a disposable AWS demo, push the failing change to main and confirm CodeBuild fails and deployment is not reached. Restore the test.
- After a successful deployment, change the health-validation script to `exit 1` (demo only), push, approve and confirm the deployment fails and CodeDeploy attempts rollback. Restore the script in Git immediately. Verify the previous revision is running via SSM. The first deployment has no previous successful revision to restore.
- A dependency audit can fail when new advisories are published; update affected packages rather than bypassing the gate.

## Security and limitations

Private encrypted/versioned artifact storage, scoped IAM policies, IMDSv2, encrypted EC2 storage, no inbound ports, non-root application process, manual approval and vulnerability scanning. The demo uses one instance, a public IP for outbound connectivity, local Terraform state, and in-place deployment (brief downtime). No load balancer, high availability, remote state or production SLA. Dependencies are version-ranged rather than fully locked; deployment installs them again, so exact artifact reproducibility is not guaranteed. A production implementation should lock dependencies, use immutable artifacts, private subnets, remote state with locking and tighter network controls. Review IAM in your account; no AWS deployment has been performed as part of preparing this repository.

## Cleanup

Resources incur AWS charges (including EC2, public IPv4, pipeline, build and storage). Run `terraform destroy` in the Terraform directory after demonstrating the project. The demo artifact bucket is configured to delete its contents on destroy. CodeBuild-created report groups and the pre-existing GitHub connection may need separate cleanup; do not delete a shared connection. Never commit state files, actual tfvars, credentials or secrets.

## References

- [Terraform AWS provider](https://registry.terraform.io/providers/hashicorp/aws/latest/docs)
- [GitHub source connections](https://docs.aws.amazon.com/codepipeline/latest/userguide/action-reference-CodestarConnectionSource.html)
- [CodeBuild test reports](https://docs.aws.amazon.com/codebuild/latest/userguide/test-reporting.html)
- [CodeDeploy rollback](https://docs.aws.amazon.com/codedeploy/latest/userguide/deployments-rollback-and-redeploy.html)
