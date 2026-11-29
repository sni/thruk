IMAGE=thruk-oss-scanner

prepare:
	@echo "prepare" does nothing for this test

wait_start:
	@echo "wait_start" does nothing for this test

update:
	@echo "update" does nothing for this test

test:
	cd ../../../ && \
	$(TIMEOUT_CMD) docker build --progress plain \
		-f ./.ci/oss-scanner/Dockerfile \
		-t $(IMAGE) \
		.

wait_start:

test_verbose:

clean:
	-docker image rm $(IMAGE)

extra_clean:
