variable "project" {
  type    = string
  default = "gym-backend"
}

variable "env" {
  type    = string
  default = "prod"
}

variable "region" {
  type    = string
  default = "us-east-1"
}

# Provide your token at deploy time: 
#   terraform apply -var='auth_token=...'
variable "auth_token" {
  type      = string
  sensitive = true
}

variable "alarm_email" {
  type    = string
  default = "YOUR_EMAIL@example.com"
}
