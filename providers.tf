terraform {
  required_providers {
    libvirt = {
      source  = "dmacvicar/libvirt"
      version = "0.8.3"
    }
    null = {
      source = "hashicorp/null"
    }
  }
}

provider "libvirt" {
  uri = "qemu:///system"
}
