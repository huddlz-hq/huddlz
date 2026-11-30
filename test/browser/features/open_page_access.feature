@open_page_access_browser
Feature: An open page follows a change of access in the browser
  Scenario: An administrator who loses the role is taken out of the open admin area
    Given I have the admin Users page open in a browser
    When another administrator removes my administrator role
    Then the browser takes me out of the admin area

  Scenario: A page I may still see is refreshed where it is
    Given I have my profile open in a browser
    When an administrator makes me an administrator
    Then my open profile offers the admin area
    And going back does not land on the same page again

  Scenario: A refreshed page keeps my place past the navigation
    Given I have my profile open in a browser
    And I have skipped to the page content with the keyboard
    When an administrator makes me an administrator
    Then my open profile offers the admin area
    And keyboard focus is in the page content
    And the address still points at the page content
    And going back does not land on the same page again
