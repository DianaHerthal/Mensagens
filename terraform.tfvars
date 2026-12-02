ssh_public_key_file  = "~/.ssh/id_ed25519.pub"
ssh_private_key_file = "~/.ssh/id_ed25519"
image_source_path    = "~/Downloads/ubuntu-26.04-minimal-cloudimg-amd64.img"

vms = {
  "app-server"  = { vcpu = 2, memory = 2048, disk_size = 10737418240 }
  "nginx-proxy" = { vcpu = 1, memory = 1024, disk_size = 10737418240 }
  "db-server"   = { vcpu = 2, memory = 2048, disk_size = 32212254720 }
}