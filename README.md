# Terraform Libvirt VM

This Terraform configuration creates and manages a virtual machine using the libvirt provider. It is configured to be secure and flexible, keeping sensitive information out of version control.

## Prerequisites

Before you begin, ensure you have the following installed and configured:

### 1. Terraform

Terraform must be installed on your system. You can download it from the [official Terraform website](https://www.terraform.io/downloads.html).

### 2. KVM/Libvirt

Install the required packages for KVM and libvirt on a Debian/Ubuntu-based system:

```bash
sudo apt update
sudo apt install -y qemu-kvm libvirt-daemon-system libvirt-clients bridge-utils virt-manager cloud-image-utils
```

After installation, you may need to adjust the libvirt configuration to avoid permission issues. Edit `/etc/libvirt/qemu.conf` and set `security_driver = "none"`:

```bash
sudo sed -i 's/#security_driver = "tap"/security_driver = "none"/' /etc/libvirt/qemu.conf
sudo systemctl restart libvirtd
```

## Configuration

This project requires you to provide some configuration values.

1.  **Create a `terraform.tfvars` file:**

    This file is used to store sensitive or environment-specific variables. It is ignored by git, so your secrets are safe.

    ```bash
    cp terraform.tfvars.example terraform.tfvars
    ```
    *(Note: I will create `terraform.tfvars.example` in the next step)*

2.  **Edit `terraform.tfvars`:**

    Open the `terraform.tfvars` file and provide the following values:

    -   `ssh_public_key_file`: Your SSH public key.
    -   `ssh_private_key_file`: Your SSH private key.
    -   `image_source_path`: The path to the cloud image you want to use. The default is `~/Downloads/noble-server-cloudimg-amd64.img`.

## Usage

Once you have completed the prerequisites and configuration, you can use the following Terraform commands to manage the virtual machine:

1.  **Initialize Terraform:**

    This command initializes the working directory, downloading the necessary provider plugins.

    ```bash
    terraform init
    ```

2.  **Plan the changes:**

    This command shows you what changes Terraform will make to your infrastructure.

    ```bash
    terraform plan
    ```

3.  **Apply the changes:**

    This command applies the changes and creates the virtual machine.

    ```bash
    terraform apply
    ```

4.  **Destroy the infrastructure:**

    This command will destroy all the resources created by this configuration.

    ```bash
    terraform destroy
    ```

## Essential Virsh Commands

Here are some of the most essential `virsh` commands for managing your VM:

| Command                      | Description                               |
| ---------------------------- | ----------------------------------------- |
| `virsh list --all`           | List all virtual machines.                |
| `virsh start <vm-name>`      | Start a virtual machine.                  |
| `virsh shutdown <vm-name>`   | Gracefully shut down a virtual machine.   |
| `virsh destroy <vm-name>`    | Forcefully stop a virtual machine.        |
| `virsh reboot <vm-name>`     | Reboot a virtual machine.                 |
| `virsh console <vm-name>`    | Connect to the virtual machine's console. |
| `virsh dominfo <vm-name>`    | Show information about a virtual machine. |
| `virsh domifaddr <vm-name>`  | Show the IP address of a virtual machine. |
| `virsh net-list --all`       | List all virtual networks.                |
| `virsh pool-list --all`      | List all storage pools.                   |
| `virsh vol-list <pool-name>` | List all volumes in a storage pool.       |

### Connecting to the System Libvirt

By default, `virsh` connects to the session instance. To manage system-wide VMs, you need to connect to the system instance. You can do this in two ways:

1.  **Use the `-c` flag:**

    ```bash
    virsh -c qemu:///system list --all
    ```

2.  **Set the `LIBVIRT_DEFAULT_URI` environment variable:**

    Add the following line to your `~/.bashrc` or `~/.zshrc` file:

    ```bash
    export LIBVIRT_DEFAULT_URI="qemu:///system"
    ```

    Then, reload your shell configuration:

    ```bash
    source ~/.bashrc
    ```
ansible-playbook -i inventory.yaml playbook.yaml
