# terraform_data is part of Terraform: the tests need no provider and no cloud account.
variable "git_revision" {
  type = string
}

variable "size" {
  type    = number
  default = 1
}

variable "password" {
  type      = string
  default   = "first-secret"
  sensitive = true
}

variable "note" {
  type    = string
  default = "a"
}

resource "terraform_data" "app" {
  input = {
    image    = var.git_revision
    size     = var.size
    password = var.password
  }
}

output "note" {
  value = var.note
}
