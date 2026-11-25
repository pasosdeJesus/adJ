# Entorno de desarrollo con IA: VM invitada adJ

Este documento describe el entorno que crean `arboldd/usr/local/adJ/prep-vm-ia-anfitrion`
y `arboldd/usr/local/adJ/prep-vm-ia-invitado` (solicitud
[R-#19](https://gitlab.com/pasosdeJesus/adJ/-/issues/19)): una VM adJ usada para
desarrollar adJ con un agente IA (Crush + DeepSeek). Los detalles propios de
*cada* máquina viven aquí y no en `doc/aprendizajes-compilacion.md`, que sólo
recoge patrones de compilación válidos para cualquier versión.

Si algo no coincide con lo esperado en esta VM, la fuente de verdad son los
scripts de `prep-vm-ia-*`, y la corrección debe ir a ellos, no a este documento.

---

## 1. Topología (vmd con `local interface`)

```
anfitrion OpenBSD (vmd)
  ├── 100.64.1.1 ──── gateway DHCP interno de vmd
  ├── 100.64.1.2 ──── VM adJ-ia     (100.64.1.3)  — desarrollo adJ
  └── NFS export: 100.64.0.0/16 → /var/www
```

Valores por omisión de `prep-vm-ia-anfitrion`:

| Variable | Valor por omisión |
|----------|-------------------|
| `VM_NOMBRE` | `adJ-ia` |
| `RED_IP_HOST` | `100.64.1.2` |
| `RED_IP_VM` | `100.64.1.3` |
| `RED_MASCARA` | `255.255.0.0` |
| `NFS_PATH` | `/var/www` |
| `NFS_RED` | `100.64.0.0` |

El anfitrión exporta con:

```sh
/var/www -alldirs -network=100.64.0.0 -mask=255.255.0.0 -maproot=root
```

y habilita `portmap mountd nfsd`. La VM invitada monta `/var/www` con
`rw,nosuid,soft,intr,tcp` y lo deja en `/etc/fstab`. Si no hay NFS,
`prep-vm-ia-invitado` crea `/var/www` local (sin espacio compartido).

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

`prep-vm-ia-invitado` instala Go en `/usr/local/go`, compila `crush` en
`~/go/bin` y escribe `~/.config/crush/crush.json` con los proveedores
`deepseek` (`https://api.deepseek.com/v1`) y `deepseek-thinking`
(`https://api.deepseek.com/anthropic`). La clave se toma de la variable de
entorno `DEEPSEEK_API_KEY`; nunca se guarda en el repositorio.

En esta VM el catálogo está limitado a `deepseek-v4-flash`: los modelos Pro
son demasiado costosos para el proyecto (`AGENTS.md` §13).

El CLI `m` llega por el paquete `mystuff/devel/m`; mientras no esté instalado,
`~/comp/m/bin/m` sirve como árbol de desarrollo (`m ai:framework`,
`m ai:principles`, `m ai:adJ`, `m ai:skill`).

## 5. Nota operativa del agente

En este entorno, `doas` está bloqueado como orden directa de la herramienta y
se ejecuta con `zsh -c "doas ..."`. Es una particularidad de esta VM, no parte
del flujo normal de adJ.

## 6. Qué queda en `aprendizajes-compilacion.md`

Sólo lo que no depende de esta máquina: el patrón "los artefactos grandes van
fuera del disco raíz, con ruta configurable por `DIRIMG`", la exigencia de
`wxallowed` para los JIT y los permisos de los `*-orig`.
