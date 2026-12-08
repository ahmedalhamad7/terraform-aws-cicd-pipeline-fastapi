terraform {
  required_version = ">= 1.6"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.0" }
  }
}
provider "aws" {
  region = var.region
}
variable "region" {
  type = string
  default = "eu-west-1"
}
variable "repository" {
  type = string
  default = "ahmedalhamad7/terraform-aws-cicd-pipeline"
}
variable "connection_arn" {
  type = string
  description = "ARN of an authorized GitHub AWS CodeConnections connection in this region"
}
variable "subnet_id" {
  type = string
  description = "Existing public subnet with internet gateway route"
}
variable "vpc_id" {
  type = string
}
data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}
data "aws_ssm_parameter" "ami" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}
locals {
  name = "terraform-cicd-demo"
  arn = "arn:${data.aws_partition.current.partition}"
  account = data.aws_caller_identity.current.account_id
  report_arn = "${local.arn}:codebuild:${var.region}:${local.account}:report-group/${local.name}-application-tests"
}
resource "aws_s3_bucket" "artifacts" {
  bucket_prefix = "terraform-cicd-demo-"
  force_destroy = true
}
resource "aws_s3_bucket_public_access_block" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id
  block_public_acls = true
  block_public_policy = true
  ignore_public_acls = true
  restrict_public_buckets = true
}
resource "aws_s3_bucket_server_side_encryption_configuration" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}
resource "aws_s3_bucket_versioning" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id
  versioning_configuration { status = "Enabled" }
}
resource "aws_iam_role" "service" {
  for_each = { build = "codebuild.amazonaws.com", pipeline = "codepipeline.amazonaws.com", deploy = "codedeploy.amazonaws.com", instance = "ec2.amazonaws.com" }
  name = "${local.name}-${each.key}"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = each.value } }] })
}
resource "aws_iam_role_policy_attachment" "deploy" {
  role = aws_iam_role.service["deploy"].name
  policy_arn = "${local.arn}:iam::aws:policy/service-role/AWSCodeDeployRole"
}
resource "aws_iam_role_policy_attachment" "ssm" {
  role = aws_iam_role.service["instance"].name
  policy_arn = "${local.arn}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}
resource "aws_iam_role_policy" "artifacts" {
  for_each = toset(["build", "pipeline", "instance"])
  role = aws_iam_role.service[each.key].id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = ["s3:GetBucketLocation", "s3:GetBucketVersioning", "s3:ListBucket"], Resource = aws_s3_bucket.artifacts.arn },
    { Effect = "Allow", Action = each.key == "instance" ? ["s3:GetObject", "s3:GetObjectVersion"] : ["s3:GetObject", "s3:GetObjectVersion", "s3:PutObject"], Resource = "${aws_s3_bucket.artifacts.arn}/*" }
  ] })
}
resource "aws_cloudwatch_log_group" "build" {
  name = "/aws/codebuild/${local.name}"
  retention_in_days = 14
}
resource "aws_iam_role_policy" "build" {
  role = aws_iam_role.service["build"].id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.build.arn}:*" },
    { Effect = "Allow", Action = ["codebuild:CreateReportGroup", "codebuild:CreateReport", "codebuild:UpdateReport", "codebuild:BatchPutTestCases", "codebuild:BatchPutCodeCoverages"], Resource = local.report_arn }
  ] })
}
resource "aws_codebuild_project" "build" {
  name = local.name
  service_role = aws_iam_role.service["build"].arn
  build_timeout = 15
  artifacts { type = "CODEPIPELINE" }
  source {
    type = "CODEPIPELINE"
    buildspec = "buildspec.yml"
  }
  environment {
    compute_type = "BUILD_GENERAL1_SMALL"
    image = "aws/codebuild/standard:7.0"
    type = "LINUX_CONTAINER"
    image_pull_credentials_type = "CODEBUILD"
  }
  logs_config {
    cloudwatch_logs {
      group_name = aws_cloudwatch_log_group.build.name
      status = "ENABLED"
    }
  }
  depends_on = [aws_iam_role_policy.build, aws_iam_role_policy.artifacts]
}
resource "aws_security_group" "instance" {
  name_prefix = "cicd-demo-"
  vpc_id = var.vpc_id
  description = "No inbound access; SSM administration"
  egress {
    from_port = 0
    to_port = 0
    protocol = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}
resource "aws_iam_instance_profile" "instance" {
  name = local.name
  role = aws_iam_role.service["instance"].name
}
resource "aws_instance" "app" {
  ami = data.aws_ssm_parameter.ami.value
  instance_type = "t3.micro"
  subnet_id = var.subnet_id
  associate_public_ip_address = true
  vpc_security_group_ids = [aws_security_group.instance.id]
  iam_instance_profile = aws_iam_instance_profile.instance.name
  metadata_options { http_tokens = "required" }
  root_block_device { encrypted = true }
  tags = { Name = local.name, Deployment = local.name }
  user_data = <<-SCRIPT
    #!/bin/bash
    set -euxo pipefail
    dnf install -y ruby wget python3.11 python3.11-pip
    cd /tmp
    wget https://aws-codedeploy-${var.region}.s3.${var.region}.amazonaws.com/latest/install -O codedeploy-install
    chmod +x codedeploy-install
    ./codedeploy-install auto
    systemctl enable --now codedeploy-agent
  SCRIPT
  depends_on = [aws_iam_role_policy_attachment.ssm, aws_iam_role_policy.artifacts]
}
resource "aws_codedeploy_app" "app" {
  name = local.name
  compute_platform = "Server"
}
resource "aws_codedeploy_deployment_group" "app" {
  app_name = aws_codedeploy_app.app.name
  deployment_group_name = "production"
  service_role_arn = aws_iam_role.service["deploy"].arn
  deployment_config_name = "CodeDeployDefault.AllAtOnce"
  ec2_tag_filter {
    key = "Deployment"
    value = local.name
    type = "KEY_AND_VALUE"
  }
  deployment_style {
    deployment_type = "IN_PLACE"
    deployment_option = "WITHOUT_TRAFFIC_CONTROL"
  }
  auto_rollback_configuration {
    enabled = true
    events = ["DEPLOYMENT_FAILURE"]
  }
  depends_on = [aws_instance.app, aws_iam_role_policy_attachment.deploy]
}
resource "aws_iam_role_policy" "pipeline" {
  role = aws_iam_role.service["pipeline"].id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = ["codestar-connections:UseConnection", "codeconnections:UseConnection"], Resource = var.connection_arn },
    { Effect = "Allow", Action = ["codebuild:StartBuild", "codebuild:BatchGetBuilds"], Resource = aws_codebuild_project.build.arn },
    { Effect = "Allow", Action = ["codedeploy:CreateDeployment", "codedeploy:GetDeployment", "codedeploy:GetApplication", "codedeploy:GetApplicationRevision", "codedeploy:RegisterApplicationRevision", "codedeploy:GetDeploymentConfig", "codedeploy:GetDeploymentGroup"], Resource = ["${local.arn}:codedeploy:${var.region}:${local.account}:application:${local.name}", "${local.arn}:codedeploy:${var.region}:${local.account}:deploymentgroup:${local.name}/production", "${local.arn}:codedeploy:${var.region}:${local.account}:deploymentconfig:CodeDeployDefault.AllAtOnce"] }
  ] })
}
resource "aws_codepipeline" "app" {
  name = local.name
  role_arn = aws_iam_role.service["pipeline"].arn
  artifact_store {
    location = aws_s3_bucket.artifacts.bucket
    type = "S3"
  }
  stage {
    name = "Source"
    action {
      name = "GitHub"
      category = "Source"
      owner = "AWS"
      provider = "CodeStarSourceConnection"
      version = "1"
      output_artifacts = ["source"]
      configuration = { ConnectionArn = var.connection_arn, FullRepositoryId = var.repository, BranchName = "main", DetectChanges = "true" }
    }
  }
  stage {
    name = "BuildAndTest"
    action {
      name = "BuildAndTest"
      category = "Build"
      owner = "AWS"
      provider = "CodeBuild"
      version = "1"
      input_artifacts = ["source"]
      output_artifacts = ["build"]
      configuration = { ProjectName = aws_codebuild_project.build.name }
    }
  }
  stage {
    name = "Approval"
    action {
      name = "ManualApproval"
      category = "Approval"
      owner = "AWS"
      provider = "Manual"
      version = "1"
    }
  }
  stage {
    name = "Deploy"
    action {
      name = "DeployToEC2"
      category = "Deploy"
      owner = "AWS"
      provider = "CodeDeploy"
      version = "1"
      input_artifacts = ["build"]
      configuration = { ApplicationName = aws_codedeploy_app.app.name, DeploymentGroupName = aws_codedeploy_deployment_group.app.deployment_group_name }
    }
  }
  depends_on = [aws_iam_role_policy.pipeline, aws_iam_role_policy.artifacts, aws_s3_bucket_public_access_block.artifacts, aws_s3_bucket_versioning.artifacts, aws_s3_bucket_server_side_encryption_configuration.artifacts]
}
output "instance_id" { value = aws_instance.app.id }
output "pipeline_name" { value = aws_codepipeline.app.name }
