Summary:            Zimbra components for store package
Name:               zimbra-store-components
Version:            1.0.5
Release:            1zimbra8.7b1ZAPPEND
License:            GPL-2
Requires:           zimbra-store-base, zimbra-mariadb >= 13.1.0-1zimbra10.1b1ZAPPEND, acl
Packager:           Zimbra Packaging Services <packaging-devel@zimbra.com>
Group:              Development/Languages
AutoReqProv:        no

%define debug_package %{nil}

%description
Zimbra store components pulls in all the packages used by
zimbra-store

%changelog
* Fri Dec 18 2026 Zimbra Packaging Services <packaging-devel@zimbra.com> - 1.0.5
- ZCS-22370 : Upgraded mariadb to 13.1.0
* Tue Oct 29 2024 Zimbra Packaging Services <packaging-devel@zimbra.com> - 1.0.4
- ZCS-16122, added acl as dependency to store-components
* Sat Dec 05 2020 Zimbra Packaging Services <packaging-devel@zimbra.com> - 1.0.3
- Updated zimbra-mariadb package
* Thu Sep 10 2020 Zimbra Packaging Services <packaging-devel@zimbra.com> - 1.0.2
- Updated zimbra-mariadb package
* Mon Jul 24 2017  Zimbra Packaging Services <packaging-devel@zimbra.com> - 1.0.1
- Updated zimbra-mariadb package
* Wed Sep 09 2015  Zimbra Packaging Services <packaging-devel@zimbra.com> - 1.0.0
- Initial Release

%files
