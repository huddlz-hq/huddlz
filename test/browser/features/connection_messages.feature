@connection_browser
Feature: Connection messages in a browser
  Scenario: Losing the internet is not called a failure of ours
    Given I have opened my agenda in a browser
    When my browser loses its connection
    Then I am told "We can't find the internet" and nothing else
    When my browser reconnects
    Then no connection message is shown

  Scenario: A page that fails on the server is not blamed on the internet
    Given I have opened my agenda in a browser
    When the page fails on the server
    Then I am told "Something went wrong!" and nothing else
