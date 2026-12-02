# Explicação Detalhada do Projeto — Terraform + Ansible (MongoDB)

Este documento explica **cada arquivo e cada bloco de código** do projeto, justificando por que está ali e o que faz. A arquitetura provisiona três VMs no libvirt (app, nginx, db), com MongoDB em container na VM de banco, e a aplicação Flask acessada via proxy reverso Nginx.

---

## Parte 1 — Terraform (Day 0: provisionamento)

O Terraform é responsável por criar a rede virtual isolada e as três VMs no libvirt. Ele é **declarativo**: você descreve o estado desejado e o Terraform calcula o que precisa ser feito. A idempotência é garantida pelo arquivo de estado (`terraform.tfstate`), que registra o que já foi criado.

### `providers.tf`

```hcl
terraform {
  required_providers {
    libvirt = {
      source  = "dmacvicar/libvirt"
      version = "0.8.3"
    }
  }
}

provider "libvirt" {
  uri = "qemu:///system"
}
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `required_providers` | O Terraform precisa saber qual plugin baixar e qual versão usar | Declara o provider `dmacvicar/libvirt` na versão `0.8.3` |
| `version = "0.7.6"` | A versão 0.9.x reescreveu o schema e quebrou a sintaxe usada neste projeto | Fixa a versão antiga, compatível com `source`, `format`, `base_volume_id`, blocos `disk` e `network_interface` |
| `provider "libvirt"` | Define como o Terraform se conecta ao hypervisor | Usa `qemu:///system` para gerenciar VMs de sistema (não de sessão de usuário), que é o modo necessário para redes NAT e VMs persistentes |

### `variables.tf`

```hcl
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
```

| Variável | Por que está ali | O que faz |
|---|---|---|
| `ssh_public_key_file` | O cloud-init precisa injetar a chave pública nas VMs para permitir SSH | Caminho para o arquivo `.pub` |
| `ssh_private_key_file` | Mantida por compatibilidade com o código de exemplo; o Ansible a referencia no inventário | Caminho para a chave privada |
| `image_source_path` | O Terraform precisa saber qual imagem cloud usar como base | Caminho para a imagem QCOW2 |
| `net_domain` | O libvirt usa o domínio para DNS interno da rede | `lab.local` |
| `net_address` | Define a sub-rede da rede NAT isolada | `10.10.20.0/24` |
| `vms` | Centraliza a definição das VMs em um mapa, permitindo `for_each` | Cada chave vira uma VM; cada valor define vCPU, memória e disco |
| `disk_size` da db-server | A imagem `mongo:4.4` e o volume de dados não cabem em 10 GB | 30 GB (`32212254720` bytes) evita o erro `no space left on device` |

### `main.tf`

```hcl
resource "libvirt_volume" "ubuntu-base" {
  name   = "ubuntu-base"
  pool   = "default"
  source = "file://${abspath(pathexpand(var.image_source_path))}"
  format = "qcow2"
}
```

| Atributo | Por que está ali | O que faz |
|---|---|---|
| `source` | O volume base é criado a partir da imagem cloud baixada | `pathexpand` resolve `~`; `abspath` garante caminho absoluto (evita o erro `file://ubuntu-...` relativo) |
| `format = "qcow2"` | O libvirt precisa saber o formato da imagem | Copia a imagem para o pool `default` |

```hcl
resource "libvirt_volume" "vm-disk" {
  for_each       = var.vms
  name           = "${each.key}.qcow2"
  pool           = "default"
  base_volume_id = libvirt_volume.ubuntu-base.id
  size           = each.value.disk_size
}
```

| Atributo | Por que está ali | O que faz |
|---|---|---|
| `for_each` | Cria um disco por VM definida no mapa | Itera sobre `var.vms` |
| `base_volume_id` | Cada disco deriva do volume base (copy-on-write) | Economiza espaço e acelera a criação |
| `size` | Define o tamanho do disco de cada VM | `db-server` recebe 30 GB; as demais, 10 GB |

```hcl
locals {
  public_key = file(pathexpand(var.ssh_public_key_file))
}
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `locals` | Evita repetir a leitura do arquivo em cada iteração | Lê o conteúdo da chave pública uma vez |

```hcl
data "template_file" "user_data" {
  for_each = var.vms
  template = file("${path.module}/cloud_init.yaml")
  vars = {
    hostname       = each.key
    ssh_public_key = local.public_key
    domain         = var.net_domain
  }
}
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `template_file` | O cloud-init é um template com variáveis (`${hostname}`, etc.) | Renderiza o `cloud_init.yaml` para cada VM, substituindo as variáveis |
| `vars` | Cada VM precisa de hostname e chave diferentes | Passa os valores para o template |

```hcl
data "template_file" "network_config" {
  template = file("${path.module}/network_config.cfg")
}
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `network_config` | O cloud-init precisa da configuração de rede | Renderiza o `network_config.cfg` (DHCP na interface `ens3`) |

```hcl
resource "libvirt_cloudinit_disk" "commoninit" {
  for_each       = var.vms
  name           = "${each.key}-commoninit.iso"
  user_data      = data.template_file.user_data[each.key].rendered
  network_config = data.template_file.network_config.rendered
}
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `libvirt_cloudinit_disk` | O libvirt precisa de uma ISO com user-data e network-config | Cria uma ISO por VM com o cloud-init renderizado |
| `for_each` | Uma ISO por VM | Garante hostname e chave corretos em cada uma |

```hcl
resource "libvirt_domain" "domain-ubuntu" {
  for_each = var.vms
  name     = each.key
  memory   = each.value.memory
  vcpu     = each.value.vcpu

  cloudinit = libvirt_cloudinit_disk.commoninit[each.key].id

  network_interface {
    network_name   = libvirt_network.lab_net.name
    wait_for_lease = true
  }

  console {
    type        = "pty"
    target_type = "virtio"
    target_port = "1"
  }

  disk {
    volume_id = libvirt_volume.vm-disk[each.key].id
  }

  graphics {
    type        = "spice"
    listen_type = "address"
    autoport    = true
  }
}
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `for_each` | Cria uma VM por entrada do mapa | Itera sobre `var.vms` |
| `cloudinit` | Conecta a ISO de cloud-init à VM | Injeta hostname, chave SSH e config de rede no primeiro boot |
| `network_interface` | A VM precisa estar na rede isolada | Conecta à `lab_net` e espera o DHCP atribuir IP |
| `wait_for_lease = true` | O Terraform precisa do IP para o output | Bloqueia até o DHCP entregar o lease |
| `console` | Permite acesso serial para debug | `pty` com `virtio` na porta 1 |
| `disk` | Conecta o disco da VM | Referencia o volume criado em `vm-disk` |
| `graphics` | Permite acesso via SPICE (opcional) | `autoport` escolhe uma porta livre |

```hcl
resource "libvirt_network" "lab_net" {
  name      = "lab-net"
  mode      = "nat"
  domain    = var.net_domain
  addresses = [var.net_address]

  dhcp {
    enabled = true
  }

  dns {
    enabled    = true
    local_only = true
  }
}
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `mode = "nat"` | As VMs precisam de rede isolada com saída para a internet | Cria uma rede NAT gerenciada pelo libvirt |
| `addresses` | Define a sub-rede | `10.10.20.0/24` |
| `dhcp` | As VMs obtêm IP automaticamente | Habilita DHCP na faixa `10.10.20.2–254` |
| `dns` | Resolve nomes internos (`lab.local`) | DNS local gerenciado pelo libvirt |

### `outputs.tf`

```hcl
output "ip_address" {
  value = {
    for k, v in libvirt_domain.domain-ubuntu : k => v.network_interface[0].addresses[0]
  }
}
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `output` | O Ansible precisa dos IPs para montar o inventário | Expõe um mapa `nome_da_vm → IP` após o apply |

### `cloud_init.yaml`

```yaml
#cloud-config
---
hostname: ${hostname}
fqdn: ${hostname}.${domain}
manage_etc_hosts: true
ssh_pwauth: true
disable_root: false
chpasswd:
  list: |
    root:123456
    ansible:123456
  expire: false
users:
  - name: ansible
    sudo: ALL=(ALL) NOPASSWD:ALL
    groups: users, admin
    home: /home/ansible
    shell: /bin/bash
    lock_passwd: false
    ssh-authorized-keys:
      - ${ssh_public_key}
package_update: true
packages:
  - python3
  - python3-pip
  - python3-venv
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `hostname` / `fqdn` | Cada VM precisa de nome único | Renderizado pelo `template_file` |
| `manage_etc_hosts` | Evita problemas de resolução local | Gerencia `/etc/hosts` |
| `ssh_pwauth` / `chpasswd` | Permite login por senha (útil para debug) | Define senhas para `root` e `ansible` |
| `users` | Cria o usuário `ansible` com sudo sem senha | Necessário para o Ansible executar `become: true` |
| `ssh-authorized-keys` | Injeta a chave pública | Permite SSH sem senha do host para as VMs |
| `packages` | Pré-instala o básico | `python3`, `pip`, `venv` — necessários para o Ansible e para o virtualenv da aplicação |

### `network_config.cfg`

```yaml
version: 2
ethernets:
  ens3:
    dhcp4: true
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `version: 2` | Formato do netplan | Usado pelo cloud-init para gerar a config de rede |
| `ethernets.ens3` | Interface padrão da imagem cloud | Configura DHCP na `ens3` |

### `terraform.tfvars`

```hcl
ssh_public_key_file  = "~/.ssh/id_ed25519.pub"
ssh_private_key_file = "~/.ssh/id_ed25519"
image_source_path    = "~/Downloads/noble-minimal-cloudimg-amd64.img"

vms = {
  "app-server"  = { vcpu = 2, memory = 2048, disk_size = 10737418240 }
  "nginx-proxy" = { vcpu = 1, memory = 1024, disk_size = 10737418240 }
  "db-server"   = { vcpu = 2, memory = 2048, disk_size = 32212254720 }
}
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| Chaves SSH | Valores reais para as variáveis | Substituem os `default` |
| `image_source_path` | Caminho real da imagem | Deve existir no host |
| `vms` | **Sobrescreve** o `default` do `variables.tf` | É a fonte da verdade do mapa de VMs; se omitido, usa o `default` |

---

## Parte 2 — Ansible (Day 1: configuração)

O Ansible é **idempotente** por natureza: módulos declarativos só alteram o sistema se o estado desejado diferir do atual. Handlers só disparam quando notificados por mudanças reais.

### `playbooks/inventory.yaml`

```yaml
---
all:
  vars:
    ansible_user: ansible
    ansible_ssh_private_key_file: ~/.ssh/id_ed25519
    ansible_host_key_checking: false
    ansible_python_interpreter: /usr/bin/python3

    mongo_root_user: admin
    mongo_root_password: "SenhaRoot123!"
    mongo_app_user: appuser
    mongo_app_password: "SenhaApp123!"
    mongo_db_name: appdb
    mongo_port: 27017

    app_port: 8080
    app_dir: /opt/webapp
    app_user: webapp

  children:
    app:
      hosts:
        app-server:
          ansible_host: 10.10.20.64
    nginx:
      hosts:
        nginx-proxy:
          ansible_host: 10.10.20.79
    db:
      hosts:
        db-server:
          ansible_host: 10.10.20.105
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `all.vars` | Variáveis globais para todos os hosts | Compartilhadas entre roles |
| `ansible_user` | Usuário criado pelo cloud-init | Conexão SSH |
| `ansible_ssh_private_key_file` | Chave privada do host | Autenticação SSH |
| `ansible_host_key_checking: false` | Evita prompt na primeira conexão | Aceita host keys desconhecidas |
| `ansible_python_interpreter` | Evita warning de interpreter | Aponta para o Python 3 do sistema |
| `mongo_*` | Credenciais e parâmetros do MongoDB | Usadas pela role `db` e pelo template do systemd |
| `app_*` | Parâmetros da aplicação | Usadas pela role `app` |
| `children` | Agrupa hosts por função | Permite `hosts: db`, `hosts: app`, `hosts: nginx` no playbook |
| `ansible_host` | IP real de cada VM | Deve ser atualizado após cada `terraform apply` |

### `playbooks/playbook.yaml`

```yaml
---
- name: Configurar MongoDB na VM de banco
  hosts: db
  become: true
  roles:
    - db

- name: Configurar servidor de aplicação
  hosts: app
  become: true
  roles:
    - app

- name: Configurar proxy reverso Nginx
  hosts: nginx
  become: true
  roles:
    - nginx
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| Ordem `db → app → nginx` | O app depende do banco; o nginx depende do app | Garante que cada camada esteja pronta antes da próxima |
| `become: true` | As roles instalam pacotes e gerenciam serviços | Executa como root via sudo |
| `roles` | Encapsula tarefas por função | Aplica a role correspondente a cada grupo |

---

### Role `db` — MongoDB em container

#### `playbooks/roles/db/tasks/main.yaml`

```yaml
- name: Instalar dependências do Docker
  apt:
    name:
      - apt-transport-https
      - ca-certificates
      - curl
      - gnupg
      - lsb-release
      - python3-pip
    state: present
    update_cache: true
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `apt` | Instala pré-requisitos do repositório Docker | Garante `curl`, `gnupg`, etc. |
| `state: present` | Idempotente | Não reinstala se já existe |

```yaml
- name: Criar diretório de keyrings
  file:
    path: /etc/apt/keyrings
    state: directory
    mode: "0755"
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `file` | O Docker exige o keyring em local específico | Cria `/etc/apt/keyrings` com permissões corretas |

```yaml
- name: Baixar chave GPG do Docker
  get_url:
    url: https://download.docker.com/linux/ubuntu/gpg
    dest: /etc/apt/keyrings/docker.asc
    mode: "0644"
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `get_url` | O apt precisa validar o repositório | Baixa a chave GPG oficial do Docker |

```yaml
- name: Adicionar repositório do Docker
  apt_repository:
    repo: >-
      deb [arch=amd64 signed-by=/etc/apt/keyrings/docker.asc]
      https://download.docker.com/linux/ubuntu
      {{ ansible_distribution_release }} stable
    filename: docker
    state: present
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `apt_repository` | O Docker CE não está nos repositórios padrão do Ubuntu | Adiciona o repositório oficial |
| `ansible_distribution_release` | Adapta ao codename da distro (jammy, noble) | Evita hardcode |

```yaml
- name: Instalar Docker CE e SDK Python
  apt:
    name:
      - docker-ce
      - docker-ce-cli
      - containerd.io
      - docker-buildx-plugin
      - docker-compose-plugin
      - python3-docker
    state: present
    update_cache: true
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `docker-ce*` | Motor do Docker | Executa containers |
| `python3-docker` | O módulo `community.docker` precisa do SDK Python | Permite ao Ansible gerenciar containers |

```yaml
- name: Garantir que Docker está iniciado e habilitado
  systemd:
    name: docker
    state: started
    enabled: true
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `systemd` | O Docker precisa estar rodando | Inicia e habilita no boot |

```yaml
- name: Criar volume Docker para dados do MongoDB
  community.docker.docker_volume:
    name: mongodb_data
    state: present
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `docker_volume` | Persistência dos dados fora do container | Cria volume nomeado `mongodb_data` |

```yaml
- name: Iniciar container MongoDB
  community.docker.docker_container:
    name: mongodb
    image: mongo:4.4
    state: started
    restart_policy: unless-stopped
    ports:
      - "{{ mongo_port }}:27017"
    volumes:
      - mongodb_data:/data/db
    env:
      MONGO_INITDB_ROOT_USERNAME: "{{ mongo_root_user }}"
      MONGO_INITDB_ROOT_PASSWORD: "{{ mongo_root_password }}"
      MONGO_INITDB_DATABASE: "{{ mongo_db_name }}"
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `image: mongo:4.4` | A CPU da VM não tem AVX; MongoDB 5+ exige | Usa a última versão compatível sem AVX |
| `state: started` | Idempotente | Só recria se a configuração mudar |
| `restart_policy` | Resiliência | Reinicia o container se ele cair |
| `ports` | Expõe a porta para a app-server | `27017:27017` |
| `volumes` | Persistência | Monta o volume em `/data/db` |
| `env` | Credenciais iniciais | Cria root e banco na primeira inicialização |

```yaml
- name: Aguardar MongoDB ficar pronto
  wait_for:
    host: 127.0.0.1
    port: "{{ mongo_port }}"
    delay: 5
    timeout: 30
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `wait_for` | O MongoDB leva alguns segundos para aceitar conexões | Bloqueia até a porta responder |

```yaml
- name: Verificar se usuário da aplicação já existe
  community.docker.docker_container_exec:
    container: mongodb
    command: >
      mongo --quiet -u {{ mongo_root_user }} -p {{ mongo_root_password }}
      --authenticationDatabase admin --eval '
      db.getSiblingDB("{{ mongo_db_name }}").getUser("{{ mongo_app_user }}") ? "exists" : "missing"
      '
  register: user_check
  changed_when: false
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `docker_container_exec` | Executa comando dentro do container | Usa o shell `mongo` (não `mongosh`, inexistente na 4.4) |
| `-u/-p --authenticationDatabase admin` | A autenticação está habilitada | Autentica como root no banco `admin` |
| `getUser` | Verifica existência | Retorna `exists` ou `missing` |
| `changed_when: false` | É uma consulta, não altera nada | Garante idempotência |

```yaml
- name: Criar usuário da aplicação no MongoDB
  community.docker.docker_container_exec:
    container: mongodb
    command: >
      mongo --quiet -u {{ mongo_root_user }} -p {{ mongo_root_password }}
      --authenticationDatabase admin --eval '
      db.getSiblingDB("{{ mongo_db_name }}").createUser({
        user: "{{ mongo_app_user }}",
        pwd: "{{ mongo_app_password }}",
        roles: [{ role: "readWrite", db: "{{ mongo_db_name }}" }]
      })
      '
  when: "'missing' in user_check.stdout"
  changed_when: true
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `createUser` | A aplicação precisa de um usuário com `readWrite` | Cria o usuário no banco da aplicação |
| `when` | Evita recriar o usuário | Só executa se a verificação anterior retornou `missing` |
| `changed_when: true` | Quando executa, é uma mudança real | Reporta `changed` corretamente |

---

### Role `app` — Flask + PyMongo

#### `playbooks/roles/app/tasks/main.yaml`

```yaml
- name: Instalar pacote acl
  apt:
    name: acl
    state: present
    update_cache: true
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `acl` | Sem `setfacl`, o Ansible não consegue executar tarefas como `webapp` | Permite que o Ansible compartilhe arquivos temporários com o usuário não-root |

```yaml
- name: Criar usuário da aplicação
  user:
    name: "{{ app_user }}"
    shell: /bin/bash
    state: present
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `user` | O Gunicorn não deve rodar como root | Cria o usuário `webapp` |

```yaml
- name: Criar diretório da aplicação
  file:
    path: "{{ app_dir }}"
    state: directory
    owner: "{{ app_user }}"
    group: "{{ app_user }}"
    mode: "0755"
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `file` | O código e o venv ficam em `/opt/webapp` | Cria o diretório com dono correto |

```yaml
- name: Copiar código da aplicação
  copy:
    src: app.py
    dest: "{{ app_dir }}/app.py"
    owner: "{{ app_user }}"
    group: "{{ app_user }}"
    mode: "0644"
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `copy` | O código Flask precisa estar na VM | Copia `files/app.py` para `/opt/webapp/app.py` |

```yaml
- name: Criar ambiente virtual e instalar dependências
  pip:
    name:
      - flask
      - pymongo
      - gunicorn
    virtualenv: "{{ app_dir }}/venv"
    virtualenv_command: python3 -m venv
  become_user: "{{ app_user }}"
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `pip` | Isola as dependências da aplicação | Cria o venv e instala Flask, PyMongo e Gunicorn |
| `become_user` | O venv pertence ao `webapp` | Evita problemas de permissão |

```yaml
- name: Implantar arquivo de serviço systemd
  template:
    src: webapp.service.j2
    dest: /etc/systemd/system/webapp.service
    mode: "0644"
  notify: reload systemd
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `template` | O serviço precisa das variáveis do MongoDB | Renderiza o `.j2` com host, porta, banco e credenciais |
| `notify` | Só recarrega o systemd se o arquivo mudar | Garante idempotência |

```yaml
- name: Habilitar e iniciar serviço
  systemd:
    name: webapp
    state: started
    enabled: true
    daemon_reload: true
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `systemd` | O Gunicorn precisa rodar como serviço | Inicia e habilita no boot |
| `daemon_reload` | O systemd precisa reler o unit file | Aplica mudanças no serviço |

#### `playbooks/roles/app/handlers/main.yaml`

```yaml
- name: reload systemd
  systemd:
    daemon_reload: true
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `handler` | Só executa quando notificado | Recarrega o systemd se o unit file mudou |

#### `playbooks/roles/app/templates/webapp.service.j2`

```ini
[Unit]
Description=Web Application Flask
After=network.target

[Service]
User={{ app_user }}
Group={{ app_user }}
WorkingDirectory={{ app_dir }}
Environment="MONGO_HOST={{ hostvars['db-server']['ansible_host'] }}"
Environment="MONGO_PORT={{ mongo_port }}"
Environment="MONGO_DB={{ mongo_db_name }}"
Environment="MONGO_USER={{ mongo_app_user }}"
Environment="MONGO_PASSWORD={{ mongo_app_password }}"
ExecStart={{ app_dir }}/venv/bin/gunicorn --workers 2 --bind 0.0.0.0:{{ app_port }} app:app
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `[Unit]` | Metadados do serviço | Ordem de inicialização |
| `User/Group` | Segurança | Roda como `webapp`, não root |
| `WorkingDirectory` | O Gunicorn precisa do diretório da app | `/opt/webapp` |
| `Environment` | Injeta credenciais sem hardcode no código | A app lê via `os.environ` |
| `ExecStart` | Comando do Gunicorn | 2 workers, bind em `0.0.0.0:8080` |
| `Restart=always` | Resiliência | Reinicia se cair |

#### `playbooks/files/app.py`

```python
import os
from flask import Flask, request, jsonify
from pymongo import MongoClient
from bson.objectid import ObjectId

app = Flask(__name__)

def get_db():
    host = os.environ.get("MONGO_HOST", "localhost")
    port = int(os.environ.get("MONGO_PORT", 27017))
    db_name = os.environ.get("MONGO_DB", "appdb")
    user = os.environ.get("MONGO_USER", "appuser")
    password = os.environ.get("MONGO_PASSWORD", "")
    uri = f"mongodb://{user}:{password}@{host}:{port}/{db_name}?authSource={db_name}"
    client = MongoClient(uri)
    return client[db_name]
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `os.environ` | Credenciais vêm do systemd, não do código | Mantém segredos fora do repositório |
| `uri` | String de conexão do MongoDB | `authSource=appdb` porque o usuário foi criado nesse banco |
| `MongoClient` | Driver oficial | Conecta ao MongoDB |

```python
@app.route("/")
def index():
    return "<h1>App Funcionando</h1><p>Use POST /mensagem para inserir.</p>"
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `GET /` | Health check | Confirma que a app está viva |

```python
@app.route("/mensagem", methods=["POST"])
def inserir():
    dados = request.get_json()
    conteudo = dados.get("conteudo", "sem conteudo")
    db = get_db()
    result = db.mensagens.insert_one({"conteudo": conteudo})
    return jsonify({"status": "ok", "id": str(result.inserted_id)}), 201
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `insert_one` | Demonstra persistência | Insere documento na coleção `mensagens` |
| `201` | Semântica HTTP | Recurso criado |

```python
@app.route("/mensagens", methods=["GET"])
def listar():
    db = get_db()
    docs = list(db.mensagens.find({}, {"_id": 1, "conteudo": 1}))
    return jsonify([
        {"id": str(d["_id"]), "conteudo": d["conteudo"]}
        for d in docs
    ])
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `find` | Demonstra leitura do banco | Lista todos os documentos |
| Projeção `{_id, conteudo}` | Evita expor campos internos | Retorna só o necessário |

---

### Role `nginx` — proxy reverso

#### `playbooks/roles/nginx/tasks/main.yaml`

```yaml
- name: Instalar Nginx
  apt:
    name: nginx
    state: present
    update_cache: true
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `apt` | Nginx é o proxy reverso | Instala o pacote |

```yaml
- name: Remover site padrão
  file:
    path: /etc/nginx/sites-enabled/default
    state: absent
  notify: reload nginx
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `file absent` | O site padrão conflita com o proxy | Remove o symlink |

```yaml
- name: Implantar configuração do proxy reverso
  template:
    src: proxy.conf.j2
    dest: /etc/nginx/sites-available/webapp
    mode: "0644"
  notify: reload nginx
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `template` | A config precisa do IP da app | Renderiza o `proxy.conf.j2` |

```yaml
- name: Habilitar site
  file:
    src: /etc/nginx/sites-available/webapp
    dest: /etc/nginx/sites-enabled/webapp
    state: link
  notify: reload nginx
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `file link` | O Nginx só carrega sites em `sites-enabled` | Cria o symlink |

```yaml
- name: Validar configuração do Nginx
  command: nginx -t
  changed_when: false
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `nginx -t` | Evita subir config quebrada | Valida a sintaxe |
| `changed_when: false` | É só validação | Não reporta mudança |

```yaml
- name: Garantir que Nginx está iniciado e habilitado
  systemd:
    name: nginx
    state: started
    enabled: true
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `systemd` | O Nginx precisa rodar | Inicia e habilita no boot |

#### `playbooks/roles/nginx/templates/proxy.conf.j2`

```nginx
server {
    listen 80;
    server_name _;

    location / {
        proxy_pass http://{{ hostvars['app-server']['ansible_host'] }}:{{ app_port }};
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

| Bloco | Por que está ali | O que faz |
|---|---|---|
| `listen 80` | Ponto de entrada | Recebe requisições HTTP |
| `proxy_pass` | Encaminha para o app | Usa o IP da `app-server` e porta 8080 |
| Headers `X-*` | Preservam info do cliente | IP real, protocolo e host |

---

## Resumo do fluxo

| Etapa | Ferramenta | O que comprova |
|---|---|---|
| Day 0 | `terraform apply` | Rede e três VMs criadas |
| Day 0 (idempotência) | `terraform apply` novamente | `No changes` |
| Day 1 | `ansible-playbook playbook.yaml` | MongoDB, app e Nginx configurados |
| Day 1 (idempotência) | `ansible-playbook` novamente | `changed=0` em todos os hosts |
| Funcionamento | `curl http://<nginx_ip>/` | Acesso via proxy reverso |
| Persistência | `POST /mensagem` + `GET /mensagens` | Dados no MongoDB |
| Persistência pós-restart | `docker restart mongodb` + `GET` | Dados sobrevivem ao reinício |