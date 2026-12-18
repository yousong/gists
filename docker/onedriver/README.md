It provides a variant of [headless onedriver](https://github.com/jstaf/onedriver)

# How to use it

Note that `$cacheDir` is actually a parent dir for the per mount point dir
(`/mnt` in the following example)

```sh
cacheDir="$HOME/j/c"
mountDir="$HOME/j/m"

docker run -d --name onedrive \
	--restart unless-stopped \
	-v "$cacheDir:/cache" \
	-v "$mountDir:/mnt:shared" \
	--device /dev/fuse \
	--cap-add sys_admin \
	yousong/test:onedriver \
	--cache-dir "/cache" \
	--allow-other \
	--uid `id -u` \
	--gid `id -g` \
	/mnt
```

`docker-compose.yaml` in this directory is the equivalent compose service.
