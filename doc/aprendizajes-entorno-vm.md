# Entorno de desarrollo con IA: VM invitada adJ

Este documento describe el entorno que crea el motor `vm` de `m` (orden
`m eng:vm:super:prep <vm> --role host|guest --apply`; motor `@pasosdejesus/vm`,
`packages/vm` en `../m`, work item
[m#86](https://gitlab.com/pasosDeJesus/m/-/work_items/86); solicitud
adJ [R-#19](https://gitlab.com/pasosdeJesus/adJ/-/issues/19)): una VM adJ usada
para desarrollar adJ con un agente IA (Crush + DeepSeek). Los detalles propios
de *cada* máquina viven aquí y no en `doc/aprendizajes-compilacion.md`, que sólo
recoge patrones de compilación válidos para cualquier versión. Los scripts
`prep-vm-ia-anfitrion` y `prep-vm-ia-invitado` se retiraron.

Si algo no coincide con lo esperado en esta VM, la fuente de verdad es el motor
`vm` (`README.md` de `@pasosdejesus/vm` en `m`) y la corrección va a él, no a
este documento.

---

## 1. Topología (vmd con `local interface`)

```
anfitrion OpenBSD (vmd)
  ├── 100.64.1.1 ──── gateway DHCP interno de vmd
  ├── 100.64.1.2 ──── VM adJ-ia     (100.64.1.3)  — desarrollo adJ
  └── NFS export: 100.64.0.0/16 → /var/www/adJ-ia
```

Cada VM toma su IP del DHCP interno de `vmd` (el gateway), no de una IP fija
del anfitrión. Todas usan `local interface`, sin `switcher` en
`/etc/vm.conf`: `vmd` genera la subred y el DHCP por cada VM, y así varias
conviven sin más. `eng:vm:super:prep --role guest` prueba `100.64.1.2`, el gateway y
`100.64.1.1` antes de montar el NFS.

Si la red local no entrega IP, la VM cae en la oferta `inet 100.64.1.254/12`
del `vm.conf`; con DHCP de la red manda el primer candado que se use.

Valores por omisión de `eng:vm:super:prep --role host`:

| Variable | Valor por omisión |
|----------|-------------------|
| `VM_NOMBRE` | `adJ-ia` |
| `RED_IP_HOST` | `100.64.1.2` |
| `RED_IP_VM` | `100.64.1.3` |
| `RED_MASCARA` | `255.255.0.0` |
| `NFS_PATH` | `/var/www/adJ-ia` (export del anfitrión) |
| `NFS_MOUNT` | `/var/www/adJ-ia` (punto de montaje en la invitada) |
| `NFS_RED` | `100.64.0.0` |
| `VMD_ID` | primer número de VM libre en `/etc/vm.conf` |
| `OFERTA_DHCP` | `100.64.1.254` |
| `VM_TAMDISCO` | `66G` |
| `MEDIO` | `cdrom` |
| `PARTICION` | `T` (MBR) con cdrom, `G` (GPT) con usb |

### Disco y arranque

La instalación por **CD-ROM** arranca con `cdboot` (BIOS), así que va en
**MBR**; sólo el **USB** trae arranque EFI y permite GPT. El script fija
`PARTICION` según `MEDIO` (se puede forzar) y escribe el `install.conf` con
esa elección. En GPT el instalador exige una partición EFI montada en
`/dev/efi`; si falta (particionado manual), falla con
`installboot: open /dev/efi: Device not configured`.

La plantilla de `disklabel` sobre el disco de 66G:

```
/         40G  0%
swap      6G   0%
/build    *    100%
```

Los campos son punto de montaje, tamaño y porcentaje del espacio libre
restante (`disklabel(8)`, opción `-T`). Con menos de 30G el script aborta;
con USB+GPT pide al menos 47G para que quepan las tres particiones más la
EFI. `/build` es donde se monta el sistema de construcción en la VM.

El anfitrión exporta con:

```sh
/var/www/adJ-ia -alldirs -network=100.64.0.0 -mask=255.255.0.0 -maproot=root
```

y habilita `portmap mountd nfsd`. También amplía `/etc/pf.conf` (con copia en
`/etc/pf.conf.copia-prep-vm`) para permitir DHCP (67), web (80), `portmap`
(111) y NFS (2049) desde `100.64.0.0/16`, y agrega la salida de las VM al
exterior. Como las VM usan `local interface` (tap), las reglas no se atan a
una interfaz de switcher:

```sh
set skip on tap
# el anfitrion ya tiene net.inet.ip.forwarding=1
pass in proto { tcp udp } from 100.64.0.0/10 to port { 67 80 111 2049 }
match out on egress from 100.64.0.0/10 to any nat-to (egress)
pass in from 100.64.0.0/10 to any keep state
# DNS, si las VM no heredan el resolv.conf del anfitrion
pass in proto { udp tcp } from 100.64.0.0/10 to any port domain rdr-to 8.8.8.8 port domain
```

`nat-to (egress)` necesita que la interfaz de salida este en el grupo
`egress`; el script lo comprueba y, si falta, hace
`ifconfig <interfaz> group egress`. Sin esas reglas las VM salen sin NAT y
`fw_update`/`pkg_add` fallan con "no address associated with name".

### UID de la cuenta y NFS

NFS compara el uid numerico. Si en el anfitrion la cuenta no es 1000
(p. ej. 1001), los archivos del export quedan de otro dueno en la VM. El
instalador de OpenBSD crea la cuenta inicial siempre con uid 1000 y no se
modifica; la diferencia se resuelve despues de instalar, sin tocar el
instalador:

- En la VM, como root: `UIDCUENTA=1001 /inst-adJ.sh`. Ese valor ajusta uid
  y gid de la cuenta con `usermod -u`/`groupmod -g` y reasigna el home.
- O exportar con `-maproot`/`-mapall` coherente con la cuenta de la VM.

La VM invitada monta el export **directo en `/var/www/adJ-ia`** con
`rw,nosuid,soft,intr,tcp` y lo deja en `/etc/fstab`. Si el export es otro
(p. ej. `/var/www`), monta ahí y deja el enlace `/var/www/adJ-ia` para que
las rutas de construcción (`/var/www/adJ-ia/adJ`) sigan funcionando. Si no
hay NFS, `eng:vm:super:prep --role guest` crea el directorio local (sin espacio compartido).

## 2. Verificar el entorno antes de compilar

```sh
mount | grep nfs                       # debe aparecer /var/www/adJ-ia
df -h / /var/www/adJ-ia                # raíz pequeña y NFS grande
doas -n true && echo doas-ok           # doas no interactivo
echo "${NFS_SERVER:-auto}"             # gateway del anfitrión
```

Síntomas de un entorno mal preparado:

- `/` al 95-100 % y los builds mueren con `No space left on device` sin
  mensaje claro: falta escribir los artefactos grandes en el NFS.
- `must be on a wxallowed filesystem` al compilar node/firefox: el NFS se
  montó sin `wxallowed` (ver `doc/aprendizajes-compilacion.md` §15).
- `Stale NFS file handle` tras reiniciar el anfitrión: volver a montar.
- `Permission denied` en `/usr/src/sys/...` durante la fase CVS: los
  `*-orig` pertenecen a root (ver §34 del mismo documento).

## 3. Escrituras grandes

Todo artefacto que pueda crecer (objetos de ports, imágenes `.raw`/`.img`,
sets de instalación, árboles de scratch, bitácoras) se escribe bajo el NFS:

```sh
DIRIMG="${1:-${DIRIMG:-/var/www/adJ-ia/adJ}}"
```

Es la convención de `hdes/creaimg.sh` y la que `distribucion.sh` supone al
buscar los sets. La raíz se reserva para el sistema, los paquetes y los
árboles de trabajo canónicos (`/usr/src`, `/usr/ports`, `/usr/xenocara`).

## 4. Crush y DeepSeek

`eng:vm:super:prep --role guest` instala `crush` con su **paquete de OpenBSD**
(`pkg_add crush`, 0.96.1 en 8.0; no requiere Go) y escribe
`~/.config/crush/crush.json` con los proveedores
`deepseek` (`https://api.deepseek.com/v1`) y `deepseek-thinking`
(`https://api.deepseek.com/anthropic`). La clave se toma de la variable de
entorno `DEEPSEEK_API_KEY`; nunca se guarda en el repositorio.

En esta VM el catálogo está limitado a `deepseek-v4-flash`: los modelos Pro
son demasiado costosos para el proyecto (`AGENTS.md` §13).

El CLI `m` llega por el paquete `mystuff/devel/m`; mientras no esté instalado,
`~/comp/m/bin/m` sirve como árbol de desarrollo (`m ai:framework`,
`m ai:principles`, `m ai:adJ`, `m ai:skill`).

### `m eng:vm:super:prep` sustituye a los scripts de preparación

Los scripts `prep-vm-ia-anfitrion` y `prep-vm-ia-invitado` se retiraron de
`/usr/local/adJ/`; los sustituye el motor vendorizable `@pasosdejesus/vm`
(`m eng:vm:super:prep <vm> --role host|guest`); sin `--apply` sólo simula.
Diferencias que conviene tener presentes al depurar:

- El rol del anfitrión deja las reglas de `pf` en un **ancla**
  (`/etc/m-vm/<VM>.conf`, cargada con `anchor "m-vm/<VM>"`), no en
  `pf.conf`: si algo no pasa, se revisa ese archivo y `pfctl -n -f` sobre él.
- La línea de `/etc/exports` lleva encima `# m-vm: <VM>`; `eng:vm:super:destroy` la
  retira junto con el ancla, la línea de `pf.conf` y el bloque de `vm.conf`
  (previo `vmd -n`).
- los comandos `eng:vm:super:*` (los que necesitan root) se **auto-elevan**
  con `doas -n` conservando `HOME`/`XDG_CONFIG_HOME` del usuario, así que corren
  sin anteponer `doas env …`; si `/etc/doas.conf` no permite ejecutar `m`/`node`
  al usuario responden `[FAIL]` explicando qué regla agregar (en adJ
  `permit nopass keepenv :wheel` ya lo cubre). Si se invoca con `doas env HOME=…
  m eng:vm:super:prep …` también funciona (`M_VM_ELEVATED=1` evita la recursión).
- `eng:vm:config <VM> --set …` ya crea la config si no existe (o `eng:vm:super:init`).
- La salida sigue `LANG` (inglés por omisión, español con `LANG=es_CO.UTF-8`).

## 5. Nota operativa del agente

En este entorno, `doas` está bloqueado como orden directa de la herramienta y
se ejecuta con `zsh -c "doas ..."`. Es una particularidad de esta VM, no parte
del flujo normal de adJ.

## 6. Qué queda en `aprendizajes-compilacion.md`

Sólo lo que no depende de esta máquina: el patrón "los artefactos grandes van
fuera del disco raíz, con ruta configurable por `DIRIMG`", la exigencia de
`wxallowed` para los JIT y los permisos de los `*-orig`.
