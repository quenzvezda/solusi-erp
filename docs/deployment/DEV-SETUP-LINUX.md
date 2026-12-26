# Development Setup Guide: Linux (Ubuntu/Debian)

> **Target**: Linux developer machine (Ubuntu 20.04+) dengan development tools
> **Outcome**: Complete dev environment with object storage, MariaDB, Spring Boot for local testing
> **Time**: ~30-45 min

## Current repo flow (Docker Compose)

This project now uses Docker Compose for local services, so the fastest path is:

1. Install **Git**, **Java 21**, and Docker + Compose plugin:
   ```bash
   sudo apt update
   sudo apt install -y git openjdk-21-jdk docker.io docker-compose-plugin
   ```
2. Copy `.env.example` to `.env`
3. Create the storage folders if they do not exist:
   ```bash
   mkdir -p data/storage data/mariadb
   ```
4. Start services:
   ```bash
   docker compose up -d
   ```
5. If you want the Docker MariaDB too:
   ```bash
   docker compose --profile with-db up -d
   ```
6. Run the app:
   ```bash
   mvn spring-boot:run
   ```
7. Check object storage: `curl -i http://localhost:9000/health` returns `200 OK`

## Object storage

`docker compose` runs [Versity Gateway](https://github.com/versity/versitygw), an S3-compatible server, on `http://localhost:9000`. It replaces MinIO, whose images and binaries are no longer published. The app still uses the MinIO Java SDK, so its settings keep the `MINIO_` prefix.

- The app creates the `approval-signatures` bucket on startup. If you use another name, set `MINIO_BUCKET_SIGNATURES` in `.env`.
- There is no web console. Objects are plain files in `data/storage`, so open them directly.
- Copy that folder only with tools that keep extended attributes (`cp -a`, `tar --xattrs`). The content type is stored there.

### Coming from MinIO

The old container still holds port 9000. Remove it once, then start the new one:

```bash
docker compose up -d --remove-orphans
```

The new server cannot read the old MinIO data folder. Local signatures made before the switch will not load; create new ones. Delete the old folder when you no longer need it.

---

## Prerequisites

- [ ] Ubuntu/Debian 20.04 LTS or newer
- [ ] ~20GB free disk space
- [ ] sudo access (or admin user)
- [ ] Internet connectivity
- [ ] Terminal familiarity

---

## Option A: Full Setup (Recommended for Active Development)

### Phase 1: System Preparation

```bash
# Update system
sudo apt update
sudo apt upgrade -y

# Install essential tools
sudo apt install -y \
  build-essential \
  curl \
  wget \
  git \
  unzip \
  net-tools \
  htop \
  jq \
  ca-certificates
```

### Phase 2: Install Java 21

#### 2.1 Install OpenJDK 21

```bash
# Install Java 21
sudo apt install -y openjdk-21-jdk

# Verify installation
java -version
# Expected: openjdk version "21.x.x"

javac -version
# Expected: javac 21.x.x
```

#### 2.2 Set JAVA_HOME (Optional)

```bash
# Find Java installation
update-alternatives --list java

# Add to ~/.bashrc
echo 'export JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64' >> ~/.bashrc
source ~/.bashrc

# Verify
echo $JAVA_HOME
```

### Phase 3: Install MariaDB

#### 3.1 Install MariaDB Server

```bash
# Install MariaDB
sudo apt install -y mariadb-server

# Start and enable service
sudo systemctl start mariadb
sudo systemctl enable mariadb

# Verify
sudo systemctl status mariadb
# Expected: Active: active (running)
```

#### 3.2 Secure MariaDB Installation

```bash
# Run security script
sudo mysql_secure_installation

# Prompts (recommended answers):
# - Enter current password: (press Enter)
# - Switch to unix_socket auth: N
# - Change root password: Y
#   New password: [secure_password]
# - Remove anonymous users: Y
# - Disable root login remotely: Y
# - Remove test database: Y
# - Reload privilege tables: Y
```

#### 3.3 Create Application Database

```bash
# Connect as root
sudo mysql -u root

# In MySQL prompt:
CREATE DATABASE solusi_erp_db CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER 'erp_user'@'localhost' IDENTIFIED BY 'your_secure_password';
GRANT ALL PRIVILEGES ON solusi_erp_db.* TO 'erp_user'@'localhost';
FLUSH PRIVILEGES;
EXIT;

# Test connection
mysql -u erp_user -p -e "SELECT DATABASE();"
# Enter password when prompted
```

### Phase 4: Start Object Storage

The storage server runs in Docker, also when the rest is installed natively. From the project root, with `.env` in place:

```bash
docker compose up -d storage

# Verify: expected output is 200
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:9000/health
```

### Phase 5: Configure Spring Boot Application

#### 5.1 Create application-dev.properties

```bash
# Create in repo: src/main/resources/application-dev.properties
cat > src/main/resources/application-dev.properties << 'EOF'
# Database Configuration (Local MariaDB)
spring.datasource.url=jdbc:mariadb://localhost:3306/solusi_erp_db
spring.datasource.username=erp_user
spring.datasource.password=your_secure_password
spring.datasource.driver-class-name=org.mariadb.jdbc.Driver

# JPA/Hibernate
spring.jpa.hibernate.ddl-auto=validate
spring.jpa.show-sql=false
spring.jpa.properties.hibernate.dialect=org.hibernate.dialect.MariaDBDialect

# Flyway Migrations
spring.flyway.enabled=true
spring.flyway.locations=classpath:db/migration

# Server
server.port=8080
server.servlet.context-path=/

# Logging
logging.level.root=INFO
logging.level.com.solusi.erp=DEBUG
logging.level.org.springframework.web=DEBUG

# Object Storage (Local)
minio.endpoint=http://localhost:9000
minio.presigned-endpoint=http://localhost:9000
minio.access-key=minioadmin
minio.secret-key=minioadmin
minio.buckets.signatures=approval-signatures
EOF
```

#### 5.2 Update application.yaml (if used)

```yaml
# In src/main/resources/application.yaml
spring:
  profiles:
    active: dev

minio:
  endpoint: http://localhost:9000
  presigned-endpoint: http://localhost:9000
  access-key: minioadmin
  secret-key: minioadmin
  buckets:
    signatures: approval-signatures
```

### Phase 6: Run Application

#### 6.1 Using Maven Command Line

```bash
# From project root

# Method 1: Spring Boot plugin
./mvnw clean spring-boot:run

# Method 2: With profile explicitly set
./mvnw clean spring-boot:run -Dspring-boot.run.arguments="--spring.profiles.active=dev"

# Method 3: Build and run JAR
./mvnw clean package -DskipTests
java -jar target/solusi-program-erp-*.jar --spring.profiles.active=dev
```

#### 6.2 Using IDE

**Eclipse:**
```bash
1. Import project as Maven project
2. Right-click → Run As → Spring Boot App
3. Or: Run → Run Configurations → Spring Boot
```

**IntelliJ IDEA:**
```
1. Open project
2. Edit Run Configuration
3. Add Spring Boot configuration
4. Main class: com.solusi.erp.SolusiProgramErpApplication
5. VM options: -Dspring.profiles.active=dev
6. Run or Debug
```

**VS Code:**
```bash
1. Install "Extension Pack for Java"
2. Install "Spring Boot Extension Pack"
3. File → Open Folder → Select project
4. Click "Run" on main class (SolusiProgramErpApplication)
```

### Phase 7: Verify Local Development Setup

```bash
# Test MariaDB
mysql -u erp_user -p solusi_erp_db -e "SELECT 1;"

# Test object storage
curl -i http://localhost:9000/health

# Test Spring Boot
curl http://localhost:8080/health
# Expected: {"status":"UP"}

# Check logs
tail -f nohup.out  # If running in background
# Or check IDE console if running in IDE
```

---

## Option B: Using Docker Compose

If you prefer containerized setup:

### Phase 1: Install Docker

```bash
# Install Docker
curl -fsSL https://get.docker.com -o get-docker.sh
sudo sh get-docker.sh

# Add user to docker group (no sudo needed)
sudo usermod -aG docker $USER
newgrp docker

# Verify
docker --version
```

### Phase 2: Create docker-compose-dev.yml

```bash
# Create in project root
cat > docker-compose-dev.yml << 'EOF'
version: '3.8'

services:
  mariadb:
    image: mariadb:latest
    container_name: erp-mariadb-dev
    environment:
      MYSQL_ROOT_PASSWORD: root_password
      MYSQL_DATABASE: solusi_erp_db
      MYSQL_USER: erp_user
      MYSQL_PASSWORD: erp_password
    ports:
      - "3306:3306"
    volumes:
      - erp-db:/var/lib/mysql
    networks:
      - erp-dev

  storage:
    image: versity/versitygw:v1.12.0
    container_name: erp-storage-dev
    environment:
      ROOT_ACCESS_KEY: minioadmin
      ROOT_SECRET_KEY: minioadmin
    ports:
      - "9000:9000"
    volumes:
      - erp-storage:/data
    command: ["--port", ":9000", "--health", "/health", "posix", "/data"]
    networks:
      - erp-dev

volumes:
  erp-db:
  erp-storage:

networks:
  erp-dev:
EOF
```

### Phase 3: Start Services

```bash
# Start all services
docker-compose -f docker-compose-dev.yml up -d

# Verify running
docker-compose -f docker-compose-dev.yml ps

# View logs
docker-compose -f docker-compose-dev.yml logs -f

# Stop services
docker-compose -f docker-compose-dev.yml down
```

---

## Option C: Quick Start (Minimal Setup)

For minimal overhead:

```bash
# 1. Install Java 21
sudo apt install -y openjdk-21-jdk

# 2. Install MariaDB locally
sudo apt install -y mariadb-server

# 3. Create database (from Phase 3.3 above)

# 4. Start object storage (from project root, needs Docker)
docker compose up -d storage

# 5. Run application
./mvnw clean spring-boot:run
```

---

## Common Development Tasks

### Starting Development Session (Option A)

```bash
# Terminal 1: Start MariaDB (auto-starts, verify it)
sudo systemctl status mariadb

# Terminal 2: Start object storage
docker compose up -d storage

# Terminal 3: Run application
./mvnw clean spring-boot:run
# Or in IDE: Click Run button
```

### Testing Signature Upload

```bash
# Create test file
dd if=/dev/urandom of=/tmp/test-sig.png bs=50K count=1

# Upload
curl -X POST http://localhost:8080/api/approvals/signatures/upload \
  -F "signature=@/tmp/test-sig.png" \
  -F "approvalRequestId=1"

# Verify in object storage
find data/storage/approval-signatures -name '*.png'
```

### Database Operations

```bash
# Connect to database
mysql -u erp_user -p solusi_erp_db

# List tables
SHOW TABLES;

# Query signatures
SELECT * FROM appr_signatures;

# Describe table
DESCRIBE appr_signatures;

# Backup
mysqldump -u erp_user -p solusi_erp_db > backup.sql

# Restore
mysql -u erp_user -p solusi_erp_db < backup.sql

# Exit
EXIT;
```

### Viewing Logs

```bash
# Spring Boot logs (if running in background)
tail -f nohup.out

# Or use journalctl (if installed)
journalctl -u erp -f

# Object storage logs
docker compose logs -f storage

# MariaDB logs
sudo journalctl -u mariadb -f
```

### Stopping Services

```bash
# Stop object storage
docker compose stop storage

# Stop MariaDB
sudo systemctl stop mariadb

# Or kill from IDE
# Click Stop button
```

---

## Troubleshooting

### Issue: "Port 3306 already in use"

```bash
# Find process
lsof -i :3306

# Kill process (if safe)
kill -9 <PID>

# Or restart MariaDB
sudo systemctl restart mariadb
```

### Issue: "Cannot connect to database"

```bash
# Verify MariaDB running
sudo systemctl status mariadb

# Check connection
mysql -u erp_user -p -h localhost

# Verify database exists
mysql -u erp_user -p -e "SHOW DATABASES;"
```

### Issue: "Object storage not accessible"

```bash
# Check status and logs
docker compose ps storage
docker compose logs --tail 50 storage

# Check what is using port 9000
ss -tlnp | grep 9000
```

### Issue: "Out of memory"

```bash
# Increase Java heap size in Maven
export MAVEN_OPTS="-Xmx2048m"
./mvnw clean spring-boot:run

# Or in IDE run configuration:
# VM options: -Xmx2048m
```

### Issue: storage exits with an xattr error

The filesystem that holds `data/storage` does not support extended attributes. Move the project to ext4, XFS, or Btrfs.

---

## Performance Tips

1. **Use SSD**: Much faster than HDD for development
2. **Close unused apps**: Free up RAM for IDE and databases
3. **Use Debug wisely**: Debugging slower than logging
4. **Clean databases**: Remove test data periodically
5. **Cache dependencies**: First Maven run is slow, subsequent runs faster
6. **Monitor resources**: Use `htop` to watch CPU/memory

---

## IDE Setup Recommendations

### IntelliJ IDEA (Recommended)

```bash
# Plugins to install:
# - Spring Boot Assistant
# - MariaDB
# - Database Navigator
# - REST Client

# Settings:
# - Build: Maven 3.8+
# - Java: 21 LTS
# - Enable annotation processing
# - Code style: Google Style
```

### VS Code

```bash
# Extensions:
# - Extension Pack for Java
# - Spring Boot Extension Pack
# - REST Client
# - Database Client
# - GitLens

# .vscode/launch.json:
{
  "version": "0.2.0",
  "configurations": [
    {
      "type": "java",
      "name": "ERP Dev",
      "request": "launch",
      "mainClass": "com.solusi.erp.SolusiProgramErpApplication",
      "args": "--spring.profiles.active=dev",
      "console": "integratedTerminal"
    }
  ]
}
```

### Eclipse

```bash
# Plugins:
# - Spring Tools 4
# - MariaDB Driver

# Preferences:
# - Java → Installed JREs → Add Java 21
# - Maven → Automatic Module Management
# - Code style: Google Style
```

---

## Quick Reference

```bash
# Java
java -version
javac -version

# MariaDB
mysql -u erp_user -p solusi_erp_db
sudo systemctl status mariadb
sudo systemctl restart mariadb

# Object storage
docker compose up -d storage
curl -i http://localhost:9000/health
docker compose stop storage

# Maven
./mvnw clean compile
./mvnw clean spring-boot:run
./mvnw clean test
./mvnw clean package -DskipTests

# System
df -h          # Disk usage
free -h        # Memory
htop          # System monitor
netstat -tlnp # Open ports
lsof -i :8080 # Check port 8080
```

---

## Checklist

```
Option A: Full Setup
☐ Java 21 installed
☐ MariaDB installed & running
☐ Database created
☐ Object storage running: docker compose ps storage
☐ application-dev.properties created
☐ Spring Boot runs and connects
☐ Can upload signature files

Option B: Docker Setup
☐ Docker installed
☐ docker-compose-dev.yml created
☐ Services running: docker-compose ps
☐ application-dev.properties updated
☐ Spring Boot connects to Docker services

Option C: Quick Start
☐ Java 21 installed
☐ MariaDB installed locally
☐ Object storage running
☐ Application running
☐ Ready to develop
```

---

## Next Steps

1. Choose Option A, B, or C
2. Follow setup steps
3. Verify services running
4. Run application
5. Start coding!

---

## Useful Links

- [Spring Boot Documentation](https://spring.io/projects/spring-boot)
- [MariaDB Documentation](https://mariadb.com/kb/en/)
- [Versity Gateway Documentation](https://github.com/versity/versitygw/wiki)
- [Maven Documentation](https://maven.apache.org/)

**Happy coding! 🚀**

---

*Last Updated: 2026-12-26*
*For: Solusi Program ERP Development*
*Guide: Linux Local Development Environment*
