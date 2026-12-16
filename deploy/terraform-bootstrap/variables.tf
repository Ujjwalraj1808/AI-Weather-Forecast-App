variable "region" {
  description = "AWS region of the state bucket. Use the same region as the main module."
  type        = string
  default     = "ap-south-1"
}

variable "project" {
  description = "Name prefix and Project tag."
  type        = string
  default     = "weather-app"
}

variable "github_subject" {
  description = "OIDC subject allowed to assume the plan role. Repositories using GitHub's immutable subject format also carry numeric IDs here."
  type        = string
  default     = "repo:Ujjwalraj1808/AI-Weather-Forecast-App:ref:refs/heads/main"
}

variable "create_oidc_provider" {
  description = "Create the GitHub OIDC provider. Set to false if the account already has it."
  type        = bool
  default     = true
}
