retry = n=0; until $(1); do n=$$((n+1)); [ $$n -lt 3 ] || exit 1; echo "failed, retry in 30s"; sleep 30; done


build:
	docker compose --progress plain build

prepare: build
	docker compose up --remove-orphans -d
	docker ps

update:
	$(call retry,docker compose pull --ignore-buildable --include-deps)
	for IMG in $$(grep FROM */*/Dockerfile | awk '{ print $$2 }' | grep -v local/ | sort -u); do $(call retry,docker pull $$IMG); done

clean:
	docker compose down -v --rmi all
	docker compose kill -s INT
	docker compose kill
	docker compose rm -f
