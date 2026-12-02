variable "ssh_public_key_file" {
  type = string
}

variable "ssh_private_key_file" {
  type = string
}

variable "image_source_path" {
  type    = string
  default = "~/Downloads/noble-minimal-cloudimg-amd64.img"
}

variable "net_domain" {
  type    = string
  default = "lab.local"
}

variable "net_address" {
  type    = string
  default = "10.10.20.0/24"
}

variable "vms" {
  type = map(object({
    vcpu      = number
    memory    = number
    disk_size = number
  }))
  default = {
    "app-server"  = { vcpu = 2, memory = 2048, disk_size = 10737418240 }
    "nginx-proxy" = { vcpu = 1, memory = 1024, disk_size = 10737418240 }
    "db-server"   = { vcpu = 2, memory = 2048, disk_size = 32212254720 }
  }
}