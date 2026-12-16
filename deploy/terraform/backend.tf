# State lives in S3, with S3's own lock file (no DynamoDB table needed, Terraform 1.10+).
# The bucket is created by ../terraform-bootstrap and passed in at init time:
#   terraform init -backend-config="bucket=<state_bucket>" -backend-config="region=ap-south-1"
terraform {
  backend "s3" {
    key          = "weather-app/terraform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}
