variable "region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "ap-south-1"
}

variable "project" {
  description = "Name prefix and Project tag for every resource."
  type        = string
  default     = "weather-app"
}

variable "instance_type" {
  description = "EC2 instance type. Pick one the AWS console marks \"Free tier eligible\" for your account and region."
  type        = string
  default     = "t3.micro"
}

variable "image" {
  description = "Container image to run (public on GHCR, so no registry login is needed)."
  type        = string
  default     = "ghcr.io/ujjwalraj1808/ai-weather-forecast-app:latest"
}

variable "allowed_http_cidrs" {
  description = "CIDR blocks allowed to reach the app on port 80. Narrow this to your own IP (x.x.x.x/32) for a private demo."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "weather_api_key_parameter" {
  description = "Name of an SSM Parameter Store SecureString holding the WeatherAPI key. You create it yourself, so the key never appears in Terraform code or state."
  type        = string
  default     = "/weather-app/WEATHER_API_KEY"
}

variable "vpc_cidr" {
  description = "CIDR block of the VPC."
  type        = string
  default     = "10.20.0.0/16"
}

variable "public_subnet_cidr" {
  description = "CIDR block of the single public subnet."
  type        = string
  default     = "10.20.1.0/24"
}
