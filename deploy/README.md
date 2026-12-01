# Guia de Implantação no Proxmox + Docker + Cloudflare Tunnel

Este guia coloca **toda a aplicação** (Frontend React/Vite + Banco PostgreSQL + Autenticação Supabase GoTrue + API PostgREST + HTTPS via Cloudflare Tunnel) rodando em uma única VM Linux no Proxmox.

**Hardware recomendado da VM:** `2 vCPUs` · `3 GB RAM` · `100 GB SSD` · `Ubuntu Server 24.04 LTS`.

---

## Passo 1 — Preparar a VM Ubuntu Server 24.04

Conecte via SSH na sua VM e execute:

```bash
# 1. Atualizar o sistema
sudo apt update && sudo apt upgrade -y
sudo apt install -y git curl openssl postgresql-client

# 2. Criar 2 GB de Swap (margem de segurança para 3 GB de RAM)
sudo fallocate -l 2G /swapfile
sudo chmod 600 /swapfile
sudo mkswap /swapfile
sudo swapon /swapfile
echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab

# 3. Instalar Docker + Docker Compose oficial
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker $USER
newgrp docker
```

---

## Passo 2 — Baixar o Projeto e Gerar as Chaves

```bash
sudo mkdir -p /opt/controle-paciente
sudo chown -R $USER:$USER /opt/controle-paciente
git clone https://github.com/codebybritto/SUS_HO.git /opt/controle-paciente
cd /opt/controle-paciente

# Gerar deploy/.env com senhas fortes e chaves JWT automaticamente
chmod +x deploy/generate-keys.sh deploy/backup-db.sh
bash deploy/generate-keys.sh
```

> Durante o script, informe a URL final do seu domínio (ex: `https://pacientes.seudominio.com.br`).
> Se ainda não tiver o token do Cloudflare Tunnel, pode deixar em branco e preencher depois em `deploy/.env`.

---

## Passo 3 — Subir o Banco e a Aplicação

Se você já colocou o `CLOUDFLARE_TUNNEL_TOKEN` no `deploy/.env`:

```bash
cd /opt/controle-paciente/deploy
docker compose up -d --build
```

Se quiser testar primeiro **localmente** (sem o Cloudflare Tunnel):

```bash
cd /opt/controle-paciente/deploy
docker compose up -d --build db auth rest app
```

Verifique se todos os containers estão `Up (healthy)`:

```bash
docker compose ps
```

---

## Passo 4 — Migrar os Dados do Supabase Cloud para a VM

1. No painel do **Supabase Cloud** → **Project Settings** → **Database** → copie a **Connection String (URI)** (modo *Direct* ou *Session Pooler*, porta `5432`, substituindo `[YOUR-PASSWORD]` pela senha do banco do Supabase Cloud).
2. Na VM, faça o dump dos schemas `public` e `auth` (tabelas, pacientes, unidades, médicos, usuários e senhas):

```bash
# Substitua pela URI do seu Supabase Cloud
SUPABASE_CLOUD_URI="postgresql://postgres:[SUA-SENHA]@db.jqgpxlydbijpujjnntci.supabase.co:5432/postgres"

# 1. Exportar tabelas e dados do schema public
pg_dump "$SUPABASE_CLOUD_URI" \
  --schema=public \
  --no-owner \
  --no-privileges \
  -f /tmp/backup_public.sql

# 2. Exportar usuários e credenciais do schema auth (apenas dados)
pg_dump "$SUPABASE_CLOUD_URI" \
  --schema=auth \
  --data-only \
  --table=auth.users \
  --table=auth.identities \
  --no-owner \
  --no-privileges \
  -f /tmp/backup_auth_users.sql
```

3. Importe os dados para o PostgreSQL local da VM:

```bash
# Importar schema public (tabelas, pacientes, logs, funções, RLS)
docker exec -i controle_db psql -U postgres -d postgres < /tmp/backup_public.sql

# Importar usuários e senhas existentes
docker exec -i controle_db psql -U postgres -d postgres -c "SET session_replication_role = replica;"
docker exec -i controle_db psql -U postgres -d postgres < /tmp/backup_auth_users.sql

# Garantir permissões para PostgREST (anon / authenticated / service_role)
docker exec -i controle_db psql -U postgres -d postgres <<'SQL'
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
GRANT ALL ON ALL TABLES IN SCHEMA public TO anon, authenticated, service_role;
GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO anon, authenticated, service_role;
GRANT ALL ON ALL FUNCTIONS IN SCHEMA public TO anon, authenticated, service_role;
NOTIFY pgrst, 'reload schema';
SQL

# Reiniciar auth e rest para recarregar o schema migrado
cd /opt/controle-paciente/deploy
docker compose restart auth rest

# Remover arquivos temporários de backup
rm -f /tmp/backup_public.sql /tmp/backup_auth_users.sql
```

---

## Passo 5 — Configurar o Domínio no Cloudflare Tunnel (HTTPS Automático)

1. Acesse **Cloudflare Dashboard** → **Zero Trust** → **Networks** → **Tunnels** → **Create a tunnel**.
2. Escolha **Cloudflared**, dê um nome (ex: `controle-pacientes`) e salve.
3. Copie o **Token** exibido (a string longa que começa com `eyJ...`).
4. Na VM, edite `/opt/controle-paciente/deploy/.env` e cole o token em `CLOUDFLARE_TUNNEL_TOKEN=...`.
5. Suba o container do túnel:
   ```bash
   cd /opt/controle-paciente/deploy
   docker compose up -d cloudflared
   ```
6. No painel do Cloudflare Tunnel, vá na aba **Public Hostname** → **Add a public hostname**:
   - **Subdomain:** `pacientes` *(ou o que preferir)*
   - **Domain:** `seudominio.com.br`
   - **Service Type:** `HTTP`
   - **URL:** `app:80`
7. Clique em **Save hostname**.

Pronto! Em poucos segundos o sistema estará acessível em `https://pacientes.seudominio.com.br` com HTTPS automático e sem precisar abrir nenhuma porta no roteador.

---

## Passo 6 — Ativar Backup Automático Diário (Recomendado)

Agende o backup diário às **02:00 da manhã** no `crontab`:

```bash
(crontab -l 2>/dev/null; echo "0 2 * * * /opt/controle-paciente/deploy/backup-db.sh >> /var/log/controle-paciente-backup.log 2>&1") | crontab -
```

Os backups compactados ficam salvos em `/opt/backups/controle-paciente/` com retenção automática dos últimos **14 dias**.

---

## Como Atualizar o Sistema no Futuro

Sempre que houver novas alterações no repositório GitHub:

```bash
cd /opt/controle-paciente
git pull origin main
cd deploy
docker compose up -d --build app
```
