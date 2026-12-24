PKG_ROOT := $(shell pwd)

include $(PKG_ROOT)/../../package.def

pvers := $(MARIADB_VERSION)
pname := mariadb
pfile := $(pname)-$(pvers).tar.gz
psrc_file := $(SRC_DIR)/$(pfile)
purl := https://archive.mariadb.org/$(pname)-$(pvers)/source/$(pfile)
zname := zimbra-$(pname)
zspec := $(pname).spec

.PHONY: all getsrc setup build clean pkgadd pkgadd_rpm pkgadd_deb pkgrm

all: clean getsrc build pkgrm1

# $(@D) == directory part of the target
getsrc: $(psrc_file)
$(psrc_file):
	$(MKDIR) $(@D) && $(CD) $(@D) && $(WGET) $(purl)

pkgadd: pkgadd_$(PKG_EXT)

pkgadd_rpm:
	$(PKG_EXTRACT) zimbra-base zimbra-openssl-$(PKG_DEV) cmake libaio-devel ncurses-devel

pkgadd_deb:
	@if [ "$(BUILD_PLATFORM)" = "UBUNTU20_64" ]; then \
		echo "--- Upgrading CMake for Ubuntu 20 (MariaDB 13.1 compatibility) ---"; \
		sudo apt-get update -qq; \
		sudo apt-get install -y apt-transport-https ca-certificates gnupg software-properties-common; \
		wget -O - https://apt.kitware.com/keys/kitware-archive-latest.asc 2>/dev/null | gpg --dearmor - | sudo tee /etc/apt/trusted.gpg.d/kitware.gpg >/dev/null; \
		sudo apt-add-repository "deb https://apt.kitware.com/ubuntu/ focal main"; \
		sudo apt-get update -qq; \
		sudo apt-get install -y cmake; \
		echo "CMake upgraded to $$(cmake --version | head -1)"; \
	fi
	$(PKG_EXTRACT) zimbra-base zimbra-openssl-$(PKG_DEV) cmake libaio-dev libncurses5-dev
	
pkgrm: pkgrm%
pkgrm%:
	$(PKG_PURGE) zimbra-base

setup:
	$(generic-setup)

build: pkgadd setup build_$(PKG_EXT)

# MariaDB bundles OpenSSL libraries under a second path; avoid duplicate RPM build-id links.
build_rpm: specfile = SPECS/$(zspec)
build_rpm:
	$(CD) $(PLATFORM_DIR)/$(zname)/rpm && \
	$(replace-pkginfo) $(specfile) && \
	$(replace-pathinfo) $(specfile) && \
	perl -pi -e 's|^Name:|%global _build_id_links none\nName:|' $(specfile) && \
	perl -pi -e 's|zimbra-openssl-devel = ([^[:space:]]+)|zimbra-openssl-devel >= $$1|' $(specfile) && \
	perl -pi -e 's|-DCMAKE_CXX_STANDARD=11|-DCMAKE_CXX_STANDARD=11 -DCMAKE_C_FLAGS=-fcommon -DDISABLE_LIBMYSQLCLIENT_SYMBOL_VERSIONING=TRUE|' $(specfile) && \
	perl -pi -e 's|libssl\.so\.1\.0\.0 /opt/zimbra/common/lib/libcrypto\.so\.1\.0\.0|libssl.so.* /opt/zimbra/common/lib/libcrypto.so.*|' $(specfile) && \
	$(MKDIR) BUILD BUILDROOT RPMS SOURCES SRPMS && \
	$(CP) $(psrc_file) SOURCES/$(zname)-$(pvers).tar.gz && \
	$(PKG_BUILD) $(specfile)

build_deb: z_tgz = $(zname)_$(pvers).orig.tar.gz
build_deb: z_shlibs = $(subst $(zname)/,,$(wildcard $(zname)/debian/z*.shlibs))
build_deb:
	$(CD) $(PLATFORM_DIR)/$(zname) && \
	$(replace-pkginfo) debian/changelog $(z_shlibs) && \
	$(replace-pathinfo) debian/rules && \
	perl -pi -e 's|-DCMAKE_CXX_STANDARD=11|-DCMAKE_CXX_STANDARD=11 -DCMAKE_C_FLAGS=-fcommon -DDISABLE_LIBMYSQLCLIENT_SYMBOL_VERSIONING=TRUE|' debian/rules && \
	perl -pi -e 's|libssl\.so\.1\.0\.0 /opt/zimbra/common/lib/libcrypto\.so\.1\.0\.0|libssl.so.* /opt/zimbra/common/lib/libcrypto.so.*|' debian/rules && \
	$(CP) $(psrc_file) ../$(z_tgz) && \
	$(TAR) xfz ../$(z_tgz) --strip-components=1 --exclude=debian && \
	$(PKG_BUILD)

clean: pkgrm cleanup_cmake
	$(generic-clean)

cleanup_cmake:
	@if [ "$(BUILD_PLATFORM)" = "UBUNTU20_64" ]; then \
		echo "--- Restoring default CMake for Ubuntu 20 ---"; \
		sudo apt-get remove -y cmake kitware-archive-keyring 2>/dev/null || true; \
		sudo apt-add-repository --remove "deb https://apt.kitware.com/ubuntu/ focal main" 2>/dev/null || true; \
		sudo rm -f /etc/apt/trusted.gpg.d/kitware.gpg; \
		sudo apt-get update -qq; \
		sudo apt-get install -y cmake; \
		echo "CMake restored to default: $$(cmake --version | head -1)"; \
	fi