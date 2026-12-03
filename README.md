# Microservicios con Docker Compose y AWS Fargate

Este proyecto reutiliza los servicios de la actividad «Microservicios local». Cada API conserva su Dockerfile, dependencias, rutas y archivo SQLite. Las mismas imágenes se ejecutan en AWS con PostgreSQL en Amazon RDS.

| API | Tecnología | Puerto | Rutas principales | Base en RDS |
| --- | --- | --- | --- | --- |
| users-api | Python, Flask y SQLAlchemy | 8000 | `/users`, `/users/{id}` | `users_db` |
| auth-api | Java 17 y Hibernate | 8001 | `/login`, `/credentials`, `/credentials/{username}` | `auth_db` |
| orders-api | Go y GORM | 8002 | `/orders`, `/orders/{id}`, `PATCH /orders/{id}/status` | `orders_db` |
| products-api | JavaScript, Express y Sequelize | 8003 | `/products`, `/products/{id}` | `products_db` |

Las cuatro APIs tienen `GET /health`. Las credenciales se crean con `POST /credentials` usando `username` y `password`. En SQLite se conserva el usuario ficticio `admin` de la actividad anterior. En AWS puedes crear una credencial ficticia con la prueba de abajo. El servicio registra cada intento de inicio de sesión en `login_attempts`.

## Prueba local con Docker Compose

Requiere Docker Desktop con contenedores Linux y PowerShell 7. Ejecutar desde la raíz del proyecto.

```powershell
docker compose up --build -d
docker compose ps
./aws/demo.ps1 -Phase Create
docker compose up -d --force-recreate
# Espera a que los cuatro endpoints /health respondan.
./aws/demo.ps1 -Phase Verify
docker compose down
```

La primera fase crea, lee y actualiza un registro por servicio. La segunda lee los mismos registros después del reemplazo, verifica el inicio de sesión y borra los registros de prueba. Compose monta cuatro volúmenes con nombres diferentes en `/data`. `docker compose down` conserva esos volúmenes.

## Despliegue en AWS

Inicia sesión con AWS CLI y verifica la identidad con `aws sts get-caller-identity`. Usa una VPC con dos subredes públicas en zonas de disponibilidad distintas, con ruta al Internet Gateway. Indica la IP pública del equipo de demostración en `-ClientCidr` como `IP/32`. El grupo de seguridad limita el acceso HTTP a ese origen porque son APIs académicas para datos ficticios y sus rutas CRUD carecen de autenticación.

```powershell
$region = 'us-east-1'
$subnets = @('subnet-REEMPLAZAR1', 'subnet-REEMPLAZAR2')
./aws/deploy.ps1 -Region $region -VpcId 'vpc-REEMPLAZAR' -Subnets $subnets -ClientCidr 'IP/32'
./aws/endpoints.ps1 -Region $region
./aws/demo.ps1 -Region $region -Phase Create
```

Si tu cuenta no tiene una VPC para la práctica, crea una red dedicada y obtén sus parámetros. Los comandos siguientes requieren que AWS CLI ya tenga una sesión activa.

~~~powershell
aws cloudformation deploy --region $region --stack-name microservicios-lab-network --template-file aws/network.json
$red = aws cloudformation describe-stacks --region $region --stack-name microservicios-lab-network --query 'Stacks[0].Outputs' --output json | ConvertFrom-Json
$vpc = ($red | Where-Object OutputKey -eq VpcId).OutputValue
$subnets = ($red | Where-Object OutputKey -eq Subnets).OutputValue -split ','
$ip = (Invoke-RestMethod https://checkip.amazonaws.com).Trim()
./aws/deploy.ps1 -Region $region -VpcId $vpc -Subnets $subnets -ClientCidr "$ip/32"
~~~

El script crea cuatro repositorios privados de ECR, autentica Docker, publica y verifica cada imagen. CloudFormation crea el clúster, cuatro definiciones de tarea, cuatro servicios Fargate y una instancia RDS PostgreSQL privada. Una tarea temporal prepara cuatro bases y sus usuarios, revoca los permisos de conexión públicos en esas bases y activa los servicios. Secrets Manager suministra las contraseñas individuales. Los roles de ejecución tienen acceso a sus respectivos secretos. El grupo de seguridad de RDS admite PostgreSQL desde las tareas ECS.

Las imágenes reciben `DB_ENGINE=postgres`, `DB_HOST`, `DB_NAME`, `DB_USER` y `DB_PASSWORD` en AWS. Cuando `DB_ENGINE` está ausente, usan SQLite y `DB_PATH` permite escoger la ruta del archivo. Las conexiones PostgreSQL solicitan TLS. El proceso de demostración parte de registros nuevos en AWS.

### Sustitución de tareas y logs

```powershell
$servicios = ./aws/endpoints.ps1 -Region $region
$cluster = aws cloudformation describe-stacks --region $region --stack-name microservicios-lab-app --query "Stacks[0].Outputs[?OutputKey=='Cluster'].OutputValue | [0]" --output text
foreach ($servicio in $servicios) {
    aws ecs update-service --region $region --cluster $cluster --service $servicio.Service --force-new-deployment --query 'service.serviceName'
}
aws ecs wait services-stable --region $region --cluster $cluster --services ($servicios.Service)
./aws/endpoints.ps1 -Region $region
./aws/demo.ps1 -Region $region -Phase Verify
aws cloudformation describe-stacks --region $region --stack-name microservicios-lab-app --query 'Stacks[0].Outputs'
```

Compara los ARN de tarea antes y después de la sustitución. Usa los nombres de los grupos de logs que devuelve CloudFormation con `aws logs tail NOMBRE --since 15m --region $region`. Antes de la fase Verify, ejecuta ./aws/rds-evidence.ps1 -Region $region. La tarea temporal consulta las cuatro bases desde la VPC y muestra las filas de ejemplo y la matriz de permisos CONNECT. Solo deben salir positivos los cuatro pares de usuario y base correspondientes.

## Guion para el video

1. Graba `docker compose ps`, los volúmenes y la prueba local antes y después de recrear los contenedores.
2. En ECR, muestra las cuatro imágenes etiquetadas. En ECS, muestra los servicios y las tareas Fargate con sus puertos.
3. En RDS, muestra la instancia privada y consulta un registro ficticio en cada base. Muestra los resultados de la comprobación de aislamiento.
4. Ejecuta ambas fases de la prueba en AWS y muestra los ARN de las tareas antes y después de reemplazarlas. Abre los logs de CloudWatch.
5. Muestra el repositorio público con el código y las plantillas. Mantén fuera de la grabación las credenciales y la pantalla de valores de Secrets Manager.

## Limpieza después de grabar

La eliminación borra la instancia RDS de la práctica con sus registros y los repositorios ECR con sus imágenes.

```powershell
aws cloudformation delete-stack --region $region --stack-name microservicios-lab-app
aws cloudformation wait stack-delete-complete --region $region --stack-name microservicios-lab-app
aws cloudformation delete-stack --region $region --stack-name microservicios-lab-ecr
aws cloudformation wait stack-delete-complete --region $region --stack-name microservicios-lab-ecr
# Solo si creaste la red dedicada para esta práctica.
aws cloudformation delete-stack --region $region --stack-name microservicios-lab-network
aws cloudformation wait stack-delete-complete --region $region --stack-name microservicios-lab-network
```

## Referencias

- [Tutorial de Joan Amengual](https://www.youtube.com/watch?v=iZC_8Jo2P70&t=1903s). ECS y Fargate desde 20:17, e imágenes privadas en ECR desde 44:00.
- [Roles IAM para Amazon ECS](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/ecs-iam-role-overview.html).
- [Amazon RDS para PostgreSQL y TLS](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/PostgreSQL.Concepts.General.SSL.html).
