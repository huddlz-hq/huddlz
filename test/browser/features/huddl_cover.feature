@browser_smoke @huddl_cover_browser
Feature: Huddl covers that cannot be loaded
  Scenario Outline: The group's initials stand in for a cover that cannot be loaded
    Given I run a group with an upcoming huddl whose cover cannot be loaded
    When I open <page> in a browser to see that huddl
    Then the group's initials show where the cover would be

    Examples:
      | page                |
      | the group's huddlz  |
      | the group's page    |
      | my agenda           |
      | the huddl's page    |
