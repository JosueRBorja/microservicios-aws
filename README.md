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

## Guion para grabar la demostración

1. **Docker Compose y SQLite.** Muestra los cuatro Dockerfiles, las cuatro entradas de `volumes` y la configuración de puertos. En PowerShell ejecuta `docker compose ps`, `docker volume ls` y las dos fases de la prueba local de este README. Muestra el mismo identificador antes y después de recrear los contenedores.
2. **Publicación de imágenes.** En Amazon ECR abre los cuatro repositorios de `microservicios-lab-ecr`. Muestra las etiquetas y los digests. Si quieres grabar un `docker push` real sin cambiar los servicios activos, usa los comandos de abajo para añadir una etiqueta de demostración a cada imagen existente.
3. **Despliegue en Fargate.** En Amazon ECS abre el clúster `microservicios-lab-app` y muestra los cuatro servicios, el tipo Fargate y una tarea en ejecución por servicio. Abre las definiciones de tarea para ver las imágenes de ECR, los puertos, `DB_ENGINE=postgres`, `DB_NAME` y la referencia a Secrets Manager. Puedes mostrar el rol de ejecución y el grupo de seguridad. Mantén cerrada la vista que revela los valores de los secretos.
4. **RDS y acceso por API.** En RDS muestra la instancia PostgreSQL privada. Ejecuta `./aws/endpoints.ps1 -Region $region` y `./aws/demo.ps1 -Region $region -Phase Create`. Luego ejecuta `./aws/rds-evidence.ps1 -Region $region` para mostrar los registros y la matriz de permisos. En esa matriz, cada usuario debe tener acceso únicamente a su propia base de la práctica.
5. **Persistencia y CloudWatch.** Sigue la sección «Sustitución de tareas y logs». Muestra que cambiaron los cuatro ARN y que las tareas nuevas recuperan los mismos registros. La fase `Verify` borra únicamente los registros de esa prueba. Abre los logs de la API y, al final, muestra el repositorio público.

### Grabar una publicación en ECR

La etiqueta nueva conserva la versión que ya utilizan las tareas Fargate. La primera línea de autenticación envía la contraseña temporal directamente a Docker.

~~~powershell
$region = 'us-east-1'
$reps = aws cloudformation describe-stacks --region $region --stack-name microservicios-lab-ecr --query 'Stacks[0].Outputs[].OutputValue' --output json | ConvertFrom-Json
$registry = $reps[0].Split('/')[0]
aws ecr get-login-password --region $region | docker login --username AWS --password-stdin $registry
$demoTag = 'video-' + (Get-Date -Format 'yyyyMMddHHmmss')
foreach ($repo in $reps) {
    $repoName = $repo.Substring($registry.Length + 1)
    $tag = aws ecr describe-images --region $region --repository-name $repoName --query 'reverse(sort_by(imageDetails[?imageTags!=null], &imagePushedAt))[0].imageTags[0]' --output text
    if ($LASTEXITCODE -or $tag -eq 'None') { throw "No hay una imagen etiquetada en $repoName" }
    docker pull "${repo}:${tag}"
    if ($LASTEXITCODE) { throw "Falló la descarga de $repoName" }
    docker tag "${repo}:${tag}" "${repo}:${demoTag}"
    if ($LASTEXITCODE) { throw "Falló el etiquetado de $repoName" }
    docker push "${repo}:${demoTag}"
    if ($LASTEXITCODE) { throw "Falló la publicación de $repoName" }
    aws ecr describe-images --region $region --repository-name $repoName --image-ids "imageTag=$demoTag" --query 'imageDetails[0].{Etiqueta:imageTags[0],Digest:imageDigest}'
    if ($LASTEXITCODE) { throw "Falló la verificación de $repoName" }
}
~~~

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
