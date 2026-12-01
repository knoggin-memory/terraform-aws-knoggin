# SPDX-License-Identifier: Apache-2.0
# The example, planned against a mock provider with the values of
# terraform.tfvars.example: nothing reaches AWS, and no credential is needed. A plan
# runs every check the module makes of its variables.

# The provider checks the form of the ARNs and IDs it is handed, so the mock gives
# real-looking ones.
mock_provider "aws" {
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::111122223333:role/knoggin" }
  }
  mock_resource "aws_iam_instance_profile" {
    defaults = { arn = "arn:aws:iam::111122223333:instance-profile/knoggin-hosts" }
  }
  mock_resource "aws_lb" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:111122223333:loadbalancer/app/knoggin-router/1" }
  }
  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-east-1:111122223333:targetgroup/knoggin-router/1" }
  }
  mock_resource "aws_ecs_cluster" {
    defaults = { arn = "arn:aws:ecs:us-east-1:111122223333:cluster/knoggin" }
  }
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::knoggin-snapshots-1", bucket = "knoggin-snapshots-1" }
  }
  mock_resource "aws_launch_template" {
    defaults = { id = "lt-0123456789abcdef0" }
  }
  mock_resource "aws_ecs_task_definition" {
    defaults = {
      arn                  = "arn:aws:ecs:us-east-1:111122223333:task-definition/knoggin:1"
      arn_without_revision = "arn:aws:ecs:us-east-1:111122223333:task-definition/knoggin"
    }
  }
  mock_resource "aws_autoscaling_group" {
    defaults = { arn = "arn:aws:autoscaling:us-east-1:111122223333:autoScalingGroup:0:autoScalingGroupName/knoggin-hosts" }
  }
  mock_resource "aws_service_discovery_service" {
    defaults = { arn = "arn:aws:servicediscovery:us-east-1:111122223333:service/srv-0123456789abcdef" }
  }

  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
  mock_data "aws_region" {
    defaults = { region = "us-east-1", name = "us-east-1" }
  }
  mock_data "aws_availability_zones" {
    defaults = { names = ["us-east-1a", "us-east-1b", "us-east-1c"] }
  }
}

variables {
  region                     = "us-east-1"
  public_url                 = "https://memory.example.com"
  certificate_arn            = "arn:aws:acm:us-east-1:111122223333:certificate/00000000-0000-0000-0000-000000000000"
  image                      = "111122223333.dkr.ecr.us-east-1.amazonaws.com/knoggin@sha256:0000000000000000000000000000000000000000000000000000000000000000"
  auth_issuer                = "https://auth.example.com"
  auth_web_client_id         = "client_0000"
  auth_web_client_secret_arn = "arn:aws:secretsmanager:us-east-1:111122223333:secret:knoggin/web-client-secret-AbCdEf"
  internal_secret_arn        = "arn:aws:secretsmanager:us-east-1:111122223333:secret:knoggin/internal-secret-AbCdEf"
  internal_cert_arn          = "arn:aws:secretsmanager:us-east-1:111122223333:secret:knoggin/internal-cert-AbCdEf"
  internal_key_arn           = "arn:aws:secretsmanager:us-east-1:111122223333:secret:knoggin/internal-key-AbCdEf"
  admin_subjects             = ["user_0000"]
  allowed_emails             = ["you@example.com"]
}

run "the_example_plans_on_shared_hosts" {
  command = plan
  assert {
    condition     = output.cluster_name == "knoggin" && output.log_group_names == { lifecycle = "/knoggin/lifecycle", router = "/knoggin/router", user = "/knoggin/user" }
    error_message = "The example builds the cluster knoggin and its three log groups."
  }
}

run "the_example_plans_on_fargate" {
  command = plan
  variables {
    user_compute         = "fargate"
    max_containers       = 50
    container_memory_mib = 2048
    undelete_days        = 3
    router_env           = { KNOGGIN_SOURCE_URL = "https://github.com/you/knoggin" }
  }
  assert {
    condition     = output.cluster_name == "knoggin"
    error_message = "The example builds the cluster knoggin on Fargate too."
  }
}
